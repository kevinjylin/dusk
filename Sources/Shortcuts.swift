import SwiftUI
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
    static func captured(_ event: NSEvent) -> Chord? {
        var mods = 0
        for (flag, value): (NSEvent.ModifierFlags, Int) in [(.command,cmdKey), (.control,controlKey), (.option,optionKey), (.shift,shiftKey)] {
            if event.modifierFlags.contains(flag) { mods |= value }
        }
        guard mods & (cmdKey | optionKey | controlKey) != 0 else { return nil }
        let code = Int(event.keyCode)
        let functions = [kVK_F1,kVK_F2,kVK_F3,kVK_F4,kVK_F5,kVK_F6,kVK_F7,kVK_F8,kVK_F9,kVK_F10,kVK_F11,kVK_F12,kVK_F13,kVK_F14,kVK_F15,kVK_F16,kVK_F17,kVK_F18,kVK_F19,kVK_F20]
        let names = [kVK_Space:"Space", kVK_LeftArrow:"←", kVK_RightArrow:"→", kVK_UpArrow:"↑", kVK_DownArrow:"↓", kVK_Return:"↩", kVK_Tab:"⇥"]
        let key = functions.firstIndex(of: code).map { "F\($0 + 1)" } ?? names[code] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
        return key.isEmpty ? nil : Chord(code: code, mods: mods, key: key)
    }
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
    @Published private(set) var recording: String?
    @Published private(set) var message = ""
    private var monitor: Any?
    private var resign: NSObjectProtocol?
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
        cancel()
    }

    private func register() {
        let active = entries.filter { chord($0).code >= 0 }
        let keys = active.map { entry in
            let binding = chord(entry)
            return HotKeys.Key(code: binding.code, mods: binding.mods, repeats: entry.repeats, action: entry.action)
        }
        hotKeys.set(Settings.shortcutsOff ? [] : keys)
        message = Settings.shortcutsOff ? "Global shortcuts are off in Options." : ""
        unavailable = Set(hotKeys.failedIndices.map { active[$0].id })
        if let first = active.first(where: { unavailable.contains($0.id) }) {
            message = "Shortcut unavailable for " + first.title + ". Choose another."
        }
    }

    func cancel() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        monitor = nil
        resign = nil
        recording = nil
        register()
    }

    func record(_ entry: Entry) {
        cancel()
        hotKeys.set([])
        recording = entry.id
        message = "Press a combination with ⌘, ⌥ or ⌃. Esc cancels."
        resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.cancel() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == kVK_Escape { cancel() }
            else if let new = Chord.captured(event) { assign(new, to: entry) }
            else { NSSound.beep() }
            return nil
        }
    }

    func assign(_ new: Chord, to entry: Entry) {
        if new.code >= 0, let other = entries.first(where: {
            $0.id != entry.id && chord($0).code == new.code && chord($0).mods == new.mods
        }) {
            cancel()
            message = "Already assigned to \(other.title)."
            return
        }
        let previous = bindings[entry.id]
        bindings[entry.id] = new
        cancel()
        if unavailable.contains(entry.id) {
            bindings[entry.id] = previous
            register()
            message = new.title + " is unavailable. Choose another shortcut."
        } else { persist() }
    }

    func reset() { bindings.removeAll(); cancel(); persist() }
    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(bindings), forKey: "shortcuts.v1")
    }
}

struct ShortcutPanel: View {
    @ObservedObject var shortcuts: Shortcuts
    var body: some View {
        Section {
            Text(shortcuts.message.isEmpty ? "Click a shortcut to record a new combination." : shortcuts.message)
                .foregroundStyle(.secondary)
            HStack {
                Button("Restore Defaults") { shortcuts.reset() }
                Spacer()
                if shortcuts.recording != nil { Button("Cancel Recording") { shortcuts.cancel() } }
            }
        }
        Section {
            ForEach(shortcuts.entries) { entry in
                let key = shortcuts.chord(entry)
                let recording = shortcuts.recording == entry.id
                HStack {
                    Text(entry.title).lineLimit(1)
                    Spacer()
                    Button(recording ? "Press keys…" : key.code < 0 ? "Record" : key.title) {
                        if recording { shortcuts.cancel() } else { shortcuts.record(entry) }
                    }.buttonStyle(.bordered).frame(width: 112)
                    Button { shortcuts.assign(.none, to: entry) } label: {
                        Image(systemName: "xmark.circle")
                    }.buttonStyle(.plain).help("Clear shortcut").disabled(key.code < 0)
                }.padding(.vertical, 2)
            }
        }
    }
}
