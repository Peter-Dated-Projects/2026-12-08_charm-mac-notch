import Foundation
import Observation

/// Which apps sit in the notch, and in what order: Settings → Apps. At most six at once, and never none.
///
/// The order lists every app, on or off, so one that is switched back on returns to where it was.
@MainActor
@Observable
final class ModuleSettings {
    /// The dock holds three buttons either side of the middle.
    static let maximum = 6
    /// The order a new install starts with. The first half sits left of the middle.
    static let defaultOrder: [IslandTab] = [.files, .timer, .weather, .voice, .spotify, .calendar, .chat]

    private(set) var order: [IslandTab]
    private(set) var enabled: Set<IslandTab>
    /// Called after every change, so the island and the apps' background work follow at once.
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private let preferences: Preferences

    /// - Parameter startsOff: apps a new install leaves switched off, because they need setting up first.
    init(preferences: Preferences, startsOff: Set<IslandTab> = []) {
        self.preferences = preferences
        let known = IslandTab.allCases
        let fallback = Self.defaultOrder + known.filter { !Self.defaultOrder.contains($0) }

        // An app this build has and the saved order doesn't (it arrived in an update) goes to the end.
        var order: [IslandTab] = []
        for module in (preferences.moduleOrder ?? fallback) + fallback where !order.contains(module) {
            order.append(module)
        }
        let unsaved = Set(known).subtracting(preferences.moduleOrder ?? [])
        var enabled = Set(preferences.enabledModules ?? [])
        // Apps the saved choice never covered start as a new install would, while there is room.
        for module in order where unsaved.contains(module) && !startsOff.contains(module) && enabled.count < Self.maximum {
            enabled.insert(module)
        }
        if enabled.isEmpty, let first = order.first { enabled.insert(first) }
        self.order = order
        self.enabled = enabled
    }

    /// The apps in the dock, in order.
    var active: [IslandTab] { order.filter(enabled.contains) }

    func isOn(_ module: IslandTab) -> Bool { enabled.contains(module) }

    /// Whether `module` can be switched to `on`: the dock is not full, and the last app can't be switched off.
    func canSet(_ module: IslandTab, on: Bool) -> Bool {
        if on { return isOn(module) || enabled.count < Self.maximum }
        return !isOn(module) || enabled.count > 1
    }

    func setOn(_ module: IslandTab, _ on: Bool) {
        guard on != isOn(module), canSet(module, on: on) else { return }
        if on { enabled.insert(module) } else { enabled.remove(module) }
        save()
    }

    /// Moves an app one place earlier (-1) or later (1) in the order.
    func move(_ module: IslandTab, by offset: Int) {
        guard let index = order.firstIndex(of: module), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
        save()
    }

    /// Moves an app to `index` in the order: a drag onto the row that is there now.
    func move(_ module: IslandTab, to index: Int) {
        guard let from = order.firstIndex(of: module), order.indices.contains(index), from != index else { return }
        order.insert(order.remove(at: from), at: index)
        save()
    }

    private func save() {
        preferences.moduleOrder = order
        preferences.enabledModules = order.filter(enabled.contains)
        onChange()
    }
}
