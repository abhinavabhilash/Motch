import Foundation

// Swift Package Manager executable entry point using pure AppKit lifecycle.
// We use AppKit here instead of a SwiftUI WindowGroup so the app launches with
// zero default windows, never steals focus, and stays invisible inside the notch.
import AppKit

@main
@MainActor
enum MotchMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // Keep the app out of the Dock and app switcher (menu bar accessory only).
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
