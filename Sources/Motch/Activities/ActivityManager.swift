import Foundation

/// Coordinates all registered `ActivityProvider` instances, respects user
/// enable/disable toggles, resolves primary vs. detached minimal slots,
/// and supports sideways swipe cycling across active activities.
@MainActor
@Observable
final class ActivityManager {
    private(set) var providers: [any ActivityProvider] = []

    /// Incremented whenever any provider notifies of a change so SwiftUI views refresh cleanly.
    private(set) var revision: Int = 0

    /// Index offset used when the user swipes sideways to swap the focused activity.
    private(set) var focusOffset: Int = 0

    private let settings: AppSettings
    var onActivitiesChanged: (() -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func register(_ provider: any ActivityProvider) {
        guard !providers.contains(where: { $0.id == provider.id }) else { return }
        provider.onChange = { [weak self] in
            self?.handleProviderUpdated()
        }
        providers.append(provider)
        if isProviderEnabled(provider.id) {
            provider.start()
        }
        handleProviderUpdated()
    }

    func startEnabled() {
        for provider in providers {
            if isProviderEnabled(provider.id) {
                provider.start()
            } else {
                provider.stop()
            }
        }
        handleProviderUpdated()
    }

    func stopAll() {
        for provider in providers {
            provider.stop()
        }
    }

    func isProviderEnabled(_ id: String) -> Bool {
        settings.isActivityEnabled(id)
    }

    func setProviderEnabled(_ id: String, enabled: Bool) {
        settings.setActivityEnabled(id, enabled: enabled)
        if let provider = providers.first(where: { $0.id == id }) {
            if enabled {
                provider.start()
            } else {
                provider.stop()
            }
        }
        focusOffset = 0
        handleProviderUpdated()
    }

    /// All enabled and currently active providers, sorted by priority (highest first).
    var activeProviders: [any ActivityProvider] {
        providers
            .filter { isProviderEnabled($0.id) && $0.isActive }
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority {
                    return lhs.priority > rhs.priority
                }
                return lhs.id < rhs.id
            }
    }

    /// Rotated list honoring user sideways swipe selection.
    var orderedActiveProviders: [any ActivityProvider] {
        let list = activeProviders
        guard list.count > 1 else { return list }
        let shift = ((focusOffset % list.count) + list.count) % list.count
        if shift == 0 { return list }
        return Array(list[shift...]) + Array(list[..<shift])
    }

    var primaryActivity: (any ActivityProvider)? {
        orderedActiveProviders.first
    }

    var secondaryActivity: (any ActivityProvider)? {
        let list = orderedActiveProviders
        return list.count >= 2 ? list[1] : nil
    }

    /// Swipes sideways through active activities (returns true if something changed).
    @discardableResult
    func cycleActivity(forward: Bool) -> Bool {
        let count = activeProviders.count
        guard count > 1 else { return false }
        focusOffset = (focusOffset + (forward ? 1 : count - 1)) % count
        revision &+= 1
        onActivitiesChanged?()
        return true
    }

    /// Forces a refresh when external state changes.
    func refresh() {
        handleProviderUpdated()
    }

    private func handleProviderUpdated() {
        let count = activeProviders.count
        if count <= 1 {
            focusOffset = 0
        } else {
            focusOffset = focusOffset % count
        }
        revision &+= 1
        onActivitiesChanged?()
    }
}
