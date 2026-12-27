import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments.contains("--check") { exit(runChecks()) }
let delegate: NSApplicationDelegate = CommandLine.arguments.contains("--settings") ? SettingsApp() : App()
app.delegate = delegate
app.run()
