import SwiftUI

struct WarmthPanel: View {
    @ObservedObject var warmth: Warmth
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
                                warmth.setLocation(coordinates)
                                editing = false
                            }.disabled(coordinates == nil).keyboardShortcut(.defaultAction)
                        }
                    }.padding().frame(width: 300)
                }
            }
            if warmth.location == nil {
                Text("Using default sun times. Set a location for local sunrise and sunset.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
