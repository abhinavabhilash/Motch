import Foundation
import Network

/// Payload sent by the Motch companion browser extension over `127.0.0.1`.
struct BridgeNowPlayingPayload: Codable, Equatable, Sendable {
    let site: String
    let title: String
    let artist: String
    let album: String?
    let artworkURL: String?
    let duration: Double
    let elapsed: Double
    let isPlaying: Bool
    let url: String?
    let browser: String?
}

/// Event-driven loopback HTTP bridge (`127.0.0.1:17924`) that receives real-time
/// metadata from the Motch browser extension and queues instant playback commands.
/// Uses 100% public `Network` APIs, binds strictly to localhost, and never leaves the Mac.
@MainActor
final class LocalMediaBridge {
    static let defaultPort: UInt16 = 17924
    private static let maxBodyBytes = 64 * 1024

    var onNowPlaying: ((BridgeNowPlayingPayload) -> Void)?
    var onClear: (() -> Void)?

    private var listener: NWListener?
    private var pendingCommands: [String] = []
    private(set) var isListening: Bool = false

    func start(port: UInt16 = defaultPort) {
        guard listener == nil else { return }

        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: nwPort)

        do {
            let listener = try NWListener(using: params)
            self.listener = listener

            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self?.isListening = true
                    case .failed, .cancelled:
                        self?.isListening = false
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    self?.handleConnection(connection)
                }
            }

            listener.start(queue: .main)
        } catch {
            // Gracefully skip bridge if port is unavailable; fallback detection remains active.
            isListening = false
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isListening = false
        pendingCommands.removeAll()
    }

    func enqueueCommand(_ command: String) {
        // Keep queue bounded so stale commands never pile up.
        if pendingCommands.count >= 4 {
            pendingCommands.removeFirst()
        }
        pendingCommands.append(command)
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: .main)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else {
                    connection.cancel()
                    return
                }
                if error != nil {
                    connection.cancel()
                    return
                }

                var combined = buffer
                if let data {
                    combined.append(data)
                }
                if combined.count > Self.maxBodyBytes + 8192 {
                    self.sendResponse(on: connection, status: "413 Payload Too Large", body: #"{"error":"payload too large"}"#, origin: nil)
                    return
                }

                // Wait until we have the full HTTP header section.
                let separator = Data("\r\n\r\n".utf8)
                guard let headerRange = combined.range(of: separator) else {
                    if isComplete {
                        connection.cancel()
                    } else {
                        self.receiveHTTPRequest(on: connection, buffer: combined)
                    }
                    return
                }

                let headerData = combined[..<headerRange.lowerBound]
                let bodySoFar = combined[headerRange.upperBound...]
                guard let headerString = String(data: headerData, encoding: .utf8) else {
                    self.sendResponse(on: connection, status: "400 Bad Request", body: #"{"error":"invalid headers"}"#, origin: nil)
                    return
                }

                let lines = headerString.components(separatedBy: "\r\n")
                guard let requestLine = lines.first else {
                    connection.cancel()
                    return
                }
                let parts = requestLine.split(separator: " ")
                guard parts.count >= 2 else {
                    self.sendResponse(on: connection, status: "400 Bad Request", body: #"{"error":"bad request line"}"#, origin: nil)
                    return
                }
                let method = String(parts[0]).uppercased()
                let path = String(parts[1]).split(separator: "?").first.map(String.init) ?? "/"

                var contentLength = 0
                var origin: String?
                for line in lines.dropFirst() {
                    let lower = line.lowercased()
                    if lower.hasPrefix("content-length:"),
                       let raw = line.split(separator: ":", maxSplits: 1).last {
                        contentLength = Int(raw.trimmingCharacters(in: .whitespaces)) ?? 0
                    } else if lower.hasPrefix("origin:"),
                              let raw = line.split(separator: ":", maxSplits: 1).last {
                        origin = raw.trimmingCharacters(in: .whitespaces)
                    }
                }

                if contentLength > Self.maxBodyBytes {
                    self.sendResponse(on: connection, status: "413 Payload Too Large", body: #"{"error":"body too large"}"#, origin: origin)
                    return
                }

                if bodySoFar.count < contentLength && !isComplete {
                    self.receiveHTTPRequest(on: connection, buffer: combined)
                    return
                }

                let bodyData = Data(bodySoFar.prefix(contentLength))
                self.route(method: method, path: path, body: bodyData, origin: origin, on: connection)
            }
        }
    }

    private func route(method: String, path: String, body: Data, origin: String?, on connection: NWConnection) {
        // Handle CORS preflight cleanly for browser extensions.
        if method == "OPTIONS" {
            sendResponse(on: connection, status: "204 No Content", body: "", origin: origin)
            return
        }

        // Only accept requests from browser extensions or direct loopback clients (no arbitrary websites).
        if let origin, !isAllowedOrigin(origin) {
            sendResponse(on: connection, status: "403 Forbidden", body: #"{"error":"forbidden origin"}"#, origin: nil)
            return
        }

        switch (method, path) {
        case ("GET", "/health"):
            sendResponse(on: connection, status: "200 OK", body: #"{"ok":true,"app":"Motch"}"#, origin: origin)

        case ("GET", "/command"):
            let next = pendingCommands.isEmpty ? nil : pendingCommands.removeFirst()
            if let next {
                let escaped = next.replacingOccurrences(of: "\"", with: "\\\"")
                sendResponse(on: connection, status: "200 OK", body: "{\"command\":\"\(escaped)\"}", origin: origin)
            } else {
                sendResponse(on: connection, status: "200 OK", body: #"{"command":null}"#, origin: origin)
            }

        case ("POST", "/now-playing"):
            guard let payload = try? JSONDecoder().decode(BridgeNowPlayingPayload.self, from: body) else {
                sendResponse(on: connection, status: "400 Bad Request", body: #"{"error":"invalid json"}"#, origin: origin)
                return
            }
            onNowPlaying?(payload)
            sendResponse(on: connection, status: "200 OK", body: #"{"ok":true}"#, origin: origin)

        case ("POST", "/clear"):
            onClear?()
            sendResponse(on: connection, status: "200 OK", body: #"{"ok":true}"#, origin: origin)

        default:
            sendResponse(on: connection, status: "404 Not Found", body: #"{"error":"not found"}"#, origin: origin)
        }
    }

    private func isAllowedOrigin(_ origin: String) -> Bool {
        let lower = origin.lowercased()
        // Allow Manifest V3 extension origins and standard YouTube Music / YouTube / Spotify web origins.
        return lower.hasPrefix("chrome-extension://")
            || lower.hasPrefix("moz-extension://")
            || lower.hasPrefix("safari-web-extension://")
            || lower.hasPrefix("https://music.youtube.com")
            || lower.hasPrefix("https://www.youtube.com")
            || lower.hasPrefix("https://open.spotify.com")
    }

    private func sendResponse(on connection: NWConnection, status: String, body: String, origin: String?) {
        let bodyData = Data(body.utf8)
        var headers = [
            "HTTP/1.1 \(status)",
            "Content-Type: application/json",
            "Content-Length: \(bodyData.count)",
            "Connection: close",
            "Access-Control-Allow-Methods: GET, POST, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type"
        ]
        if let origin, isAllowedOrigin(origin) {
            headers.append("Access-Control-Allow-Origin: \(origin)")
        }
        var responseData = Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        responseData.append(bodyData)

        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
