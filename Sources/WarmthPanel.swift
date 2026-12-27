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

struct WarmthPanel: View {
    @ObservedObject var warmth: Warmth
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
        Binding(get: {
            let m = Int(warmth.wake)
            return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        }, set: { warmth.wake = floor(Warmth.minutes($0)) })
    }

    var body: some View {
        let s = warmth.schedule
        Section {
            Toggle("Scheduled warmth", isOn: $warmth.enabled)
                .disabled(warmth.fluxIsOpen || warmth.presetKelvin != nil)
        }
        Section {
            if warmth.fluxIsOpen {
                Text("Quit f.lux to let Dusk control warmth.").foregroundStyle(.secondary)
            } else if warmth.presetKelvin != nil {
                Text("A display preset is overriding the schedule.").foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 15, verticalSpacing: 12) {
                ForEach(Schedule.Phase.allCases, id: \.self) { phase in
                    GridRow {
                        Label(phase.rawValue, systemImage: phase == .day ? "sun.max.fill" : phase == .evening ? "sunset.fill" : "moon.stars.fill")
                            .gridColumnAlignment(.leading)
                        Slider(value: Binding(get: { warmth.schedule.temperatures[phase]! }, set: { warmth.set(($0 / 50).rounded() * 50, for: phase) }), in: Warmth.range)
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
                                warmth.setLocation(coordinates)
                                editing = false
                            }.disabled(coordinates == nil).keyboardShortcut(.defaultAction)
                        }
                    }.padding().frame(width: 300)
                }
                Button("Use My Location") { locator.locate { warmth.setLocation($0) } }
            }
            if !locator.message.isEmpty || warmth.location == nil {
                Text(locator.message.isEmpty ? "Using default sun times. Set a location for local sunrise and sunset." : locator.message)
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.onDisappear { locator.finish("") }
    }
}
