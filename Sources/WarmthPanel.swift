import SwiftUI
import CoreLocation

final class LocationRequest: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var message = ""
    private var manager: CLLocationManager?
    private var completion: (([Double]) -> Void)?

    func locate(_ completion: @escaping ([Double]) -> Void) {
        let manager = CLLocationManager()
        self.manager = manager
        self.completion = completion
        message = "Finding your location…"
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        else { locationManagerDidChangeAuthorization(manager) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === self.manager else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        case .restricted, .denied: finish("Location access is off. Enter coordinates manually.")
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard manager === self.manager, let c = locations.last?.coordinate else { return }
        completion?([c.latitude, c.longitude])
        finish("")
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if manager === self.manager { finish("Location unavailable. Enter coordinates manually.") }
    }

    func finish(_ status: String) {
        manager?.delegate = nil
        manager = nil
        completion = nil
        message = status
    }
}

struct DayGraph: View {
    let schedule: Schedule
    let minute: Double
    var body: some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                let width = size.width, height = size.height
                func point(_ m: Double) -> CGPoint {
                    let t = (schedule.kelvin(m) - 1200) / 5300
                    return CGPoint(x: width * m / 1440, y: 10 + (height - 20) * (1 - t))
                }
                var curve = Path()
                curve.move(to: point(0))
                for m in stride(from: 4.0, through: 1440, by: 4) { curve.addLine(to: point(m)) }
                var fill = curve
                fill.addLine(to: CGPoint(x: width, y: height))
                fill.addLine(to: CGPoint(x: 0, y: height))
                fill.closeSubpath()
                context.fill(fill, with: .color(.primary.opacity(0.055)))
                for m in [schedule.sunrise, schedule.sunset] {
                    var guide = Path()
                    guide.move(to: CGPoint(x: point(m).x, y: 0))
                    guide.addLine(to: CGPoint(x: point(m).x, y: height))
                    context.stroke(guide, with: .color(.secondary.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                context.stroke(curve, with: .color(.secondary), lineWidth: 1.5)
                let p = point(minute)
                context.fill(Path(CGRect(x: p.x, y: p.y, width: 1, height: height - p.y)), with: .color(.secondary))
                context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.primary))
            }
            .frame(height: 60)
            HStack {
                Text("12 AM"); Spacer(); Text("6 AM"); Spacer(); Text("Noon"); Spacer(); Text("6 PM"); Spacer(); Text("12 AM")
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct WarmthPanel: View {
    @ObservedObject var model: SettingsModel
    private var warmth: SettingsState.Colour { model.state.warmth }
    @StateObject private var locator = LocationRequest()
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var editing = false
    private func time(_ minute: Double) -> String {
        let m = (Int(minute.rounded()) + 1440) % 1440
        return String(format: "%d:%02d %@", (m / 60 + 11) % 12 + 1, m % 60, m < 720 ? "AM" : "PM")
    }
    private var coordinates: [Double]? {
        guard let lat = Double(latitude), let lon = Double(longitude), abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return [lat, lon]
    }
    private var wakeTime: Binding<Date> {
        let wake = model.bind(\.warmth.schedule.wake, SettingsCommand.wake)
        return Binding(get: {
            let m = Int(wake.wrappedValue)
            return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        }, set: { wake.wrappedValue = floor(Warmth.minutes($0)) })
    }

    var body: some View {
        let s = warmth.schedule
        let minute = warmth.preview ?? Warmth.minutes()
        Section {
            Toggle("Scheduled warmth", isOn: model.bind(\.warmth.enabled, SettingsCommand.warmth))
                .disabled(warmth.fluxIsOpen || warmth.presetActive)
            VStack(spacing: 6) {
                HStack {
                    Text(warmth.preview == nil ? "Daily schedule" : "Preview").foregroundStyle(.secondary)
                    Text(time(minute) + " · " + String(Int(s.kelvin(minute).rounded())) + " K")
                        .monospacedDigit()
                    Spacer()
                    Button(warmth.preview == nil ? "Preview" : "Stop", systemImage: warmth.preview == nil ? "play.fill" : "stop.fill") {
                        model.send(.togglePreview)
                    }.disabled(warmth.fluxIsOpen)
                }
                DayGraph(schedule: s, minute: minute)
            }
        }
        Section {
            if warmth.fluxIsOpen {
                Text("Quit f.lux to let Dusk control warmth.").foregroundStyle(.secondary)
            } else if warmth.presetActive {
                Text("A display preset is overriding the schedule.").foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 15, verticalSpacing: 12) {
                ForEach(Schedule.Phase.allCases, id: \.self) { phase in
                    GridRow {
                        Label(phase.rawValue, systemImage: phase == .day ? "sun.max.fill" : phase == .evening ? "sunset.fill" : "moon.stars.fill")
                            .gridColumnAlignment(.leading)
                        Slider(value: Binding(get: { warmth.schedule.temperatures[phase]! }, set: { model.warm(phase, ($0 / 50).rounded() * 50) }), in: Warmth.range)
                            .labelsHidden().accessibilityLabel(phase.rawValue).tint(.secondary)
                        Text(String(Int(s.temperatures[phase]!)) + " K").monospacedDigit().frame(width: 60, alignment: .trailing)
                    }
                }
            }
        }
        Section {
            SettingRow("Wake time", "Bedtime color by \(time(s.bedtime))") {
                DatePicker("Wake time", selection: wakeTime, displayedComponents: .hourAndMinute)
            }
            HStack {
                Label(time(s.sunrise), systemImage: "sunrise")
                Label(time(s.sunset), systemImage: "sunset")
                Spacer()
                Button("Set Manually…") {
                    latitude = warmth.location?.first.map { String($0) } ?? ""
                    longitude = warmth.location?.last.map { String($0) } ?? ""
                    editing = true
                }.popover(isPresented: $editing) {
                    VStack(alignment: .leading) {
                        Text("Location for brightness and warmth").font(.headline)
                        TextField("Latitude (−90 to 90)", text: $latitude)
                        TextField("Longitude (−180 to 180)", text: $longitude)
                        HStack {
                            Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                            Spacer()
                            Button("Apply") {
                                locator.finish("")
                                if let coordinates { model.setLocation(coordinates) }
                                editing = false
                            }.disabled(coordinates == nil).keyboardShortcut(.defaultAction)
                        }
                    }.padding().frame(width: 300)
                }
                Button("Use My Location") { locator.locate { model.setLocation($0) } }
            }
            if !locator.message.isEmpty || warmth.location == nil {
                Text(locator.message.isEmpty ? "Using default sun times. Set a location for local sunrise and sunset." : locator.message)
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.onDisappear { locator.finish("") }
        Section {
            Toggle("Pause in full-screen apps", isOn: model.bind(\.warmth.skipFullscreen, SettingsCommand.skipFullscreen))
            Toggle("Dim when warmth is paused or off", isOn: model.bind(\.warmth.dimOnPause, SettingsCommand.dimOnPause))
            HStack {
                Button("Movie Mode", systemImage: "film") { model.send(.effect(.movie)) }
                Button("Darkroom", systemImage: "moon") { model.send(.effect(.darkroom)) }
                Spacer()
                if let effect = warmth.effect { Button("End " + effect.rawValue) { model.send(.effect(effect)) } }
                else if warmth.paused { Button("Resume") { model.send(.pause(nil)) } }
                else if warmth.running {
                    Menu("Pause Warmth") {
                        Button("For an Hour") { model.send(.pause(Date() + 3600)) }
                        Button("Until Sunrise") { model.send(.pauseUntilSunrise) }
                    }.fixedSize()
                }
            }.disabled(warmth.fluxIsOpen)
        }
    }
}
