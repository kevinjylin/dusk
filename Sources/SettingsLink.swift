import AppKit
import Combine

// The settings window is a second copy of Dusk, started with --settings. macOS keeps what SwiftUI loads until the process
// that loaded it ends, so the only way for a closed window to cost nothing is for its process to end with it.
// The menu bar copy owns every setting. The window shows a snapshot and asks for changes, as one JSON message per line.

/// Everything the window shows that only the menu bar copy knows.
struct SettingsState: Codable {
    struct Screen: Codable, Identifiable {
        let id: CGDirectDisplayID
        let identity: String
        let name: String
        var level: Double
        let maxLevel: Double
        var contrast: Double?
        var volume: Double?
        let isBlackedOut: Bool
        let isFaceLit: Bool
        let canBoost: Bool
        let boosting: Bool
    }
    struct Colour: Codable {
        var enabled: Bool
        let running: Bool
        let paused: Bool
        let presetActive: Bool
        let fluxIsOpen: Bool
        let effect: Warmth.Effect?
        let preview: Double?
        var schedule: Schedule
        var location: [Double]?
        var excluded: [String: String]
        var skipFullscreen: Bool
        var dimOnPause: Bool
    }
    struct Preset: Codable, Identifiable {
        let id: String
        let name: String
        let screens: Int
        let kelvin: Double
    }
    struct Shortcut: Codable, Identifiable {
        let id: String
        let title: String
        let key: String   // empty when nothing is assigned
    }
    /// Switches that are only a stored preference.
    enum Flag: String, Codable, CaseIterable { case subContrast, overlayOnly, dimKeyboard, boostKeys }

    var screens: [Screen]
    var flags: Set<Flag>
    var boostLimit: Double
    var light: LightSettings
    var source: String
    var learning: Bool
    let lightWarning: String?
    var warmth: Colour
    let presets: [Preset]
    let activePreset: String?
    let shortcuts: [Shortcut]
    let recording: String?
    let shortcutMessage: String
    var shortcutsOn: Bool
    var brightnessKeys: Bool
    let accessibility: Bool
}

enum SettingsCommand: Codable {
    case refresh
    case brightness(CGDirectDisplayID, Double), contrast(CGDirectDisplayID, Double), volume(CGDirectDisplayID, Double)
    case blackOut(CGDirectDisplayID), faceLight(CGDirectDisplayID), boost(CGDirectDisplayID)
    case flag(SettingsState.Flag, Bool), boostLimit(Double)
    case light(LightSettings), learning(Bool), resetLearning
    case warmth(Bool), temperature(Schedule.Phase, Double), wake(Double), location([Double])
    case skipFullscreen(Bool), dimOnPause(Bool), exclude(String, String?)
    case effect(Warmth.Effect), pause(Date?), pauseUntilSunrise, togglePreview, stopPreview
    case applyPreset(String?), removePreset(String), savePreset(String)
    case shortcutsOn(Bool), brightnessKeys(Bool), record(String?), assign(String, Chord), resetShortcuts
}

/// To the window. `answered` is the last request the state takes into account.
struct SettingsUpdate: Codable {
    let answered: Int
    let show: Bool
    let page: SettingsPage?
    let state: SettingsState
}

/// To the menu bar copy.
struct SettingsRequest: Codable {
    let number: Int
    let command: SettingsCommand
}

/// Reads messages on a background thread and hands them over on the main one. Ends at the first sign that the other copy has
/// gone, or that it is a different version.
final class MessageReader<Message: Decodable> {
    private var buffer = Data()

    init(_ handle: FileHandle, closed: @escaping () -> Void, receive: @escaping (Message) -> Void) {
        handle.readabilityHandler = { [self] handle in
            let chunk = handle.availableData
            buffer.append(chunk)
            var ended = chunk.isEmpty
            while !ended, let end = buffer.firstIndex(of: 10) {
                if let message = try? JSONDecoder().decode(Message.self, from: buffer[..<end]) {
                    DispatchQueue.main.async { receive(message) }
                } else { ended = true }
                buffer.removeSubrange(...end)
            }
            if ended {
                handle.readabilityHandler = nil
                DispatchQueue.main.async(execute: closed)
            }
        }
    }
}

extension FileHandle {
    func send<Message: Encodable>(_ message: Message) {
        guard var line = try? JSONEncoder().encode(message) else { return }
        line.append(10)
        try? write(contentsOf: line)
    }
    /// Writing to a copy that has quit should fail, not end this one too.
    func survivesClosing() { _ = fcntl(fileDescriptor, F_SETNOSIGPIPE, 1) }
}

/// The menu bar copy's side: starts the window's process, keeps it up to date and carries out what it asks for.
final class SettingsHost {
    private unowned let app: App
    private var process: Process?
    private var input: FileHandle?
    private var watching: [AnyCancellable] = []
    private var answered = 0
    private var show = false, page: SettingsPage?
    private var queued = false, writing = false, stale = false
    private let writer = DispatchQueue(label: "local.dusk.settings")

    init(_ app: App) { self.app = app }

    func show(_ page: SettingsPage?) {
        show = true
        self.page = page
        if process == nil { launch() }
        push()
    }

    private func launch() {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = Bundle.main.executableURL
        process.arguments = ["--settings"]
        process.standardInput = input
        process.standardOutput = output
        do { try process.run() } catch { NSAlert(error: error).runModal(); return }
        input.fileHandleForWriting.survivesClosing()
        self.process = process
        self.input = input.fileHandleForWriting
        answered = 0
        _ = MessageReader<SettingsRequest>(output.fileHandleForReading, closed: { [weak self] in self?.ended() }) { [weak self] request in
            guard let self else { return }
            app.perform(request.command)
            answered = request.number
            push()
        }
        watching = [app.warmth.objectWillChange, app.automation.objectWillChange, app.presets.objectWillChange, app.shortcuts.objectWillChange]
            .map { $0.sink { [weak self] _ in self?.push() } }
    }

    private func ended() {
        process = nil
        input = nil
        watching = []
        app.perform(.stopPreview)
        app.perform(.record(nil))
    }

    /// Sends the current state once this turn's changes are all in. A window that is slow to read gets only the newest.
    func push() {
        guard process != nil, !queued else { return }
        queued = true
        DispatchQueue.main.async { [self] in
            queued = false
            guard let input else { return }
            guard !writing else { stale = true; return }
            let update = SettingsUpdate(answered: answered, show: show, page: page, state: app.settingsState)
            show = false
            page = nil
            writing = true
            writer.async { [self] in
                input.send(update)
                DispatchQueue.main.async { [self] in
                    writing = false
                    if stale { stale = false; push() }
                }
            }
        }
    }
}

extension App {
    var settingsState: SettingsState {
        let defaults = UserDefaults.standard
        return SettingsState(
            screens: displays.map {
                .init(id: $0.id, identity: $0.identity, name: $0.name, level: $0.level, maxLevel: $0.maxLevel, contrast: $0.contrast, volume: $0.volume,
                      isBlackedOut: $0.isBlackedOut, isFaceLit: $0.isFaceLit, canBoost: $0.canBoost, boosting: $0.boosting)
            },
            flags: Set(SettingsState.Flag.allCases.filter { defaults.bool(forKey: $0.rawValue) }),
            boostLimit: defaults.object(forKey: "boostFraction") as? Double ?? 1,
            light: automation.settings,
            source: automation.source?.identity ?? "",
            learning: automation.learning,
            lightWarning: automation.warning,
            warmth: .init(enabled: warmth.enabled, running: warmth.running, paused: warmth.pausedUntil != nil, presetActive: warmth.presetKelvin != nil,
                          fluxIsOpen: warmth.fluxIsOpen, effect: warmth.effect, preview: warmth.preview, schedule: warmth.schedule, location: warmth.location,
                          excluded: warmth.excluded, skipFullscreen: warmth.skipFullscreen, dimOnPause: warmth.dimOnPause),
            presets: presets.items.map { .init(id: $0.id, name: $0.name, screens: $0.screens.count, kelvin: $0.kelvin) },
            activePreset: presets.active,
            shortcuts: shortcuts.entries.map { let chord = shortcuts.chord($0); return .init(id: $0.id, title: $0.title, key: chord.code < 0 ? "" : chord.title) },
            recording: shortcuts.recording,
            shortcutMessage: shortcuts.message,
            shortcutsOn: !Settings.shortcutsOff,
            brightnessKeys: Settings.keysBelowZero,
            accessibility: AXIsProcessTrusted())
    }

    func perform(_ command: SettingsCommand) {
        func screen(_ id: CGDirectDisplayID, _ act: (Display) -> Void) { displays.first { $0.id == id }.map(act) }
        func preset(_ id: String) -> DisplayPreset? { presets.items.first { $0.id == id } }
        let defaults = UserDefaults.standard
        switch command {
        case .refresh: break
        case .brightness(let id, let value): screen(id) { $0.level = value; automation.manualStep($0) }
        case .contrast(let id, let value): screen(id) { $0.setContrast(value) }
        case .volume(let id, let value): screen(id) { $0.setVolume(value) }
        case .blackOut(let id): screen(id) { $0.toggleBlackOut() }
        case .faceLight(let id): screen(id) { $0.toggleFaceLight() }
        case .boost(let id): screen(id) { if $0.boosting { $0.stopBoost() } else { $0.startBoost() } }
        case .flag(let flag, let on):
            defaults.set(on, forKey: flag.rawValue)
            if flag == .subContrast || flag == .overlayOnly { displays.forEach { $0.applyDim() } }
        case .boostLimit(let value): defaults.set(value, forKey: "boostFraction")
        case .light(let settings): automation.settings = settings
        case .learning(let on): automation.learning = on
        case .resetLearning: automation.resetLearning()
        case .warmth(let on): warmth.enabled = on
        case .temperature(let phase, let kelvin): warmth.set(kelvin, for: phase)
        case .wake(let minute): warmth.wake = minute
        case .location(let coordinates): warmth.setLocation(coordinates)
        case .skipFullscreen(let on): warmth.skipFullscreen = on
        case .dimOnPause(let on): warmth.dimOnPause = on
        case .exclude(let id, let name): warmth.excluded[id] = name
        case .effect(let effect): warmth.toggle(effect)
        case .pause(let end): warmth.pause(until: end)
        case .pauseUntilSunrise: warmth.pauseUntilSunrise()
        case .togglePreview: warmth.togglePreview()
        case .stopPreview: warmth.stopPreview()
        case .applyPreset(let id): if let id { preset(id).map { presets.apply($0) } } else { presets.apply(nil) }
        case .removePreset(let id): preset(id).map { presets.remove($0) }
        case .savePreset(let name): presets.save(name)
        case .shortcutsOn(let on): setShortcuts(on)
        case .brightnessKeys(let on): setBrightnessKeys(on)
        case .record(let id): shortcuts.record(id)
        case .assign(let id, let chord): shortcuts.entries.first { $0.id == id }.map { shortcuts.assign(chord, to: $0) }
        case .resetShortcuts: shortcuts.reset()
        }
    }
}

extension NSRunningApplication {
    /// Either copy of Dusk. Its settings window being in front should not count as leaving the app it was opened from.
    var isDusk: Bool { processIdentifier == getpid() || bundleIdentifier != nil && bundleIdentifier == Bundle.main.bundleIdentifier }
}
