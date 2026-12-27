import AppKit
import Carbon.HIToolbox

/// The settings window and Dusk itself, talking through the same messages as in the app but within one process.
func checkLink() {
    let app = App()
    func entry(_ id: String) -> Shortcuts.Entry { .init(id: id, title: id.uppercased(), standard: .none, repeats: false) {} }
    app.shortcuts.configure([entry("a"), entry("b")])

    var requests: [SettingsRequest] = []
    func copy<T: Codable>(_ value: T) -> T { try! JSONDecoder().decode(T.self, from: JSONEncoder().encode(value)) }
    let model = SettingsModel(copy(app.settingsState)) { requests.append(copy($0)) }
    func answer() {
        for request in requests {
            app.perform(request.command)
            model.receive(copy(SettingsUpdate(answered: request.number, show: false, page: nil, state: app.settingsState)))
        }
        requests.removeAll()
    }

    // A change shows at once, and an answer to an earlier one does not undo it.
    let toggle = model.bind(\.warmth.enabled, SettingsCommand.warmth)
    let before = copy(SettingsUpdate(answered: 0, show: false, page: nil, state: app.settingsState))
    toggle.wrappedValue = false
    precondition(!toggle.wrappedValue && app.warmth.enabled)
    model.receive(before)
    precondition(!toggle.wrappedValue)
    answer()
    precondition(!app.warmth.enabled && !model.state.warmth.enabled)
    toggle.wrappedValue = true
    model.warm(.evening, 3000)
    model.bind(\.warmth.schedule.wake, SettingsCommand.wake).wrappedValue = 450
    model.exclude("test.app", "Test")
    model.setLocation([51.5, 0])
    model.settings.sensorContrast = true
    model.settings.rules["test.app"] = LightRule(brightness: 0.4)
    model.bind(\.learning, SettingsCommand.learning).wrappedValue = true
    model.bind(\.boostLimit, SettingsCommand.boostLimit).wrappedValue = 0.5
    for flag in SettingsState.Flag.allCases { model.bind(flag).wrappedValue = true }
    let shown = model.state
    answer()
    precondition(app.warmth.enabled && app.warmth.schedule.temperatures[.evening] == 3000 && app.warmth.wake == 450)
    precondition(app.warmth.excluded == ["test.app": "Test"] && app.warmth.location == [51.5, 0])
    precondition(app.automation.settings.sensorContrast && app.automation.settings.rules["test.app"]?.brightness == 0.4 && app.automation.learning)
    precondition(model.state.flags == shown.flags && model.state.flags.count == 4 && model.state.boostLimit == 0.5)
    precondition(model.state.warmth.excluded == shown.warmth.excluded && model.state.warmth.schedule.wake == 450)
    model.exclude("test.app", nil)
    model.settings.rules = [:]
    answer()
    precondition(app.warmth.excluded.isEmpty && app.automation.settings.rules.isEmpty)

    // Shortcuts are recorded in the window and kept by Dusk.
    let chord = Chord(code: kVK_ANSI_J, mods: cmdKey | optionKey | controlKey, key: "J")
    model.record("a")
    answer()
    precondition(app.shortcuts.recording == "a" && model.state.recording == "a")
    model.stopRecording()
    answer()
    precondition(app.shortcuts.recording == nil && model.state.recording == nil)
    model.send(.assign("a", chord))
    model.send(.assign("b", chord))
    answer()
    precondition(model.state.shortcuts.map(\.key) == [chord.title, ""] && model.state.shortcutMessage.contains("Already"))
    model.send(.resetShortcuts)

    model.send(.savePreset("Night"))
    answer()
    precondition(model.state.presets.map(\.name) == ["Night"])
    model.send(.removePreset(model.state.presets[0].id))
    model.send(.togglePreview)
    answer()
    precondition(model.state.presets.isEmpty && model.state.warmth.preview != nil)
    model.send(.stopPreview)
    model.send(.effect(.movie))
    answer()
    precondition(model.state.warmth.preview == nil && model.state.warmth.effect == .movie)
    model.send(.pause(Date() + 60))
    answer()
    precondition(model.state.warmth.paused && model.state.warmth.effect == nil)
    model.send(.pause(nil))
    answer()

    // Messages arrive whole and in order, and the end of the other copy is noticed.
    func listen(_ write: (FileHandle) -> Void) -> (numbers: [Int], closed: Int) {
        let pipe = Pipe()
        var numbers: [Int] = [], closed = 0
        _ = MessageReader<SettingsRequest>(pipe.fileHandleForReading, closed: { closed += 1 }) { numbers.append($0.number) }
        write(pipe.fileHandleForWriting)
        let limit = Date() + 2
        while closed == 0, Date() < limit { RunLoop.main.run(until: Date() + 0.01) }
        return (numbers, closed)
    }
    let whole = listen { end in
        for n in 1...200 { end.send(SettingsRequest(number: n, command: .light(LightSettings()))) }
        var line = try! JSONEncoder().encode(SettingsRequest(number: 201, command: .refresh))
        line.append(10)
        end.write(line.prefix(9))
        RunLoop.main.run(until: Date() + 0.05)
        end.write(line.dropFirst(9))
        try! end.close()
    }
    precondition(whole.numbers == Array(1...201) && whole.closed == 1)
    let foreign = listen { $0.write(Data("{\"number\":1}\n".utf8)) }
    precondition(foreign.numbers.isEmpty && foreign.closed == 1)
    let gone = Pipe()
    gone.fileHandleForWriting.survivesClosing()
    try! gone.fileHandleForReading.close()
    gone.fileHandleForWriting.send(SettingsRequest(number: 1, command: .refresh))
    print("Passed settings window link, stale answer, recording and disconnection checks")
}
