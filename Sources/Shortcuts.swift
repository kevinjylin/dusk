import AppKit
import Carbon.HIToolbox

struct Chord: Codable {
    let code: Int
    let mods: Int
    let key: String
    var title: String {
        [(controlKey,"⌃"), (optionKey,"⌥"), (shiftKey,"⇧"), (cmdKey,"⌘")]
            .filter { mods & $0.0 != 0 }.map { $0.1 }.joined() + key
    }
    static let none = Chord(code: -1, mods: 0, key: "")
}

final class Shortcuts: ObservableObject {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let standard: Chord
        let repeats: Bool
        let action: () -> Void
    }
    @Published private(set) var entries: [Entry] = []
    private var bindings = UserDefaults.standard.data(forKey: "shortcuts.v1").flatMap {
        try? JSONDecoder().decode([String:Chord].self, from: $0)
    } ?? [:]
    private let hotKeys = HotKeys()
    private var unavailable = Set<String>()

    func chord(_ entry: Entry) -> Chord { bindings[entry.id] ?? entry.standard }
    func badge(_ id: String) -> String {
        guard !Settings.shortcutsOff, !unavailable.contains(id), let entry = entries.first(where: { $0.id == id }) else { return "" }
        return chord(entry).title
    }

    func configure(_ entries: [Entry]) {
        self.entries = entries
        register()
    }

    private func register() {
        let active = entries.filter { chord($0).code >= 0 }
        let keys = active.map { entry in
            let binding = chord(entry)
            return HotKeys.Key(code: binding.code, mods: binding.mods, repeats: entry.repeats, action: entry.action)
        }
        hotKeys.set(Settings.shortcutsOff ? [] : keys)
        unavailable = Set(hotKeys.failedIndices.map { active[$0].id })
    }

}
