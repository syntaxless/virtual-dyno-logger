import DynoLoggerCore
import SwiftUI
import TurboloserKit

struct RecordView: View {
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var obd: OBDLink
    @EnvironmentObject private var gps: GPSLink
    @EnvironmentObject private var goPro: GoProFleet
    @EnvironmentObject private var phoneGPS: PhoneGPS
    @EnvironmentObject private var sessions: SessionStore
    @EnvironmentObject private var dyno: DynoBridge
    @AppStorage("vehicle") private var vehicle = ""
    @AppStorage("useGoPro") private var useGoPro = true
    @AppStorage("fetchWeather") private var fetchWeather = true
    @AppStorage("guideCoasts") private var guideCoasts = true
    @AppStorage(Garage.key) private var garage = ""
    @State private var editingProfile = false
    @State private var addingCar = false
    @State private var newCar = ""
    /// Fuel level (%) typed for runs where the car does not report one over OBD-II.
    static let fuelKey = "fuelPercent"
    @AppStorage(RecordView.fuelKey) private var fuelText = ""
    /// The fuel in the tank, an octane or blend (91, 93, E30, E85), saved with each run to tell runs apart.
    static let fuelGradeKey = "fuelGrade"
    @AppStorage(RecordView.fuelGradeKey) private var fuelGrade = ""

    var body: some View {
        ScrollViewReader { proxy in screen
            // Screenshot mode's result shot (Demo, -demoResult): bring the card to the top of the screen.
            .onChange(of: recorder.lastSaved, initial: true) {
                guard Demo.showsResult else { return }
                Task {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    withAnimation { proxy.scrollTo("dynoResult", anchor: .top) }
                }
            }
        }
    }

    private var screen: some View {
        TerminalScreen(path: "logger",
                       status: recorder.isRecording ? "● REC" : "idle",
                       statusColor: recorder.isRecording ? Color(hex: 0x8A1A10) : Phosphor.ink) {
            Panel(title: "Vehicle") {
                Menu {
                    ForEach(Garage.cars(garage, current: vehicle), id: \.self) { car in
                        Button { vehicle = car } label: {
                            if Garage.same(car, vehicle) { Label(car, systemImage: "checkmark") } else { Text(car) }
                        }
                    }
                    Divider()
                    Button { newCar = ""; addingCar = true } label: { Label("New car", systemImage: "plus") }
                } label: {
                    HStack {
                        Text(vehicle.isEmpty ? "Pick or add a car" : vehicle)
                            .foregroundStyle(vehicle.isEmpty ? Phosphor.mut : Phosphor.hi)
                        Spacer()
                        Text("v").foregroundStyle(Phosphor.dim)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .terminalField(focused: false)
                }
                .disabled(recorder.isRecording)
                .alert("New car", isPresented: $addingCar) {
                    TextField("e.g. Golf R", text: $newCar)
                        .textInputAutocapitalization(.words)
                    Button("Add", action: addCar)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Saved in the garage on the Profile tab, where you can type its weight and drag.")
                }
                Text("Names the files, like the dyno's Print image: GolfR_2026-11-18_170503.csv")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
                Button { editingProfile = true } label: { Text(profileText) }
                    .buttonStyle(BracketButtonStyle())
                    .disabled(recorder.isRecording)
                HStack(spacing: 8) {
                    Text("Fuel level (%)").font(.vtSmall).foregroundStyle(Phosphor.hi)
                    TextField("", text: $fuelText, prompt: Text(fuelPrompt).foregroundColor(Phosphor.mut))
                        .keyboardType(.decimalPad)
                        .terminalField(focused: false)
                        .frame(maxWidth: 110)
                        .disabled(recorder.isRecording)
                }
                HStack(spacing: 8) {
                    Text("Fuel (octane or blend)").font(.vtSmall).foregroundStyle(Phosphor.hi)
                    TextField("", text: $fuelGrade, prompt: Text("e.g. 93, E30").foregroundColor(Phosphor.mut))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .terminalField(focused: false)
                        .frame(maxWidth: 110)
                        .disabled(recorder.isRecording)
                }
                Text("Fuel level takes the missing fuel off the car's weight, with the tank size in Car details; the car's own reading over OBD-II is used when it has one. The octane or blend is saved with the run so you can tell pulls apart, and an E blend sets the fuel's weight.")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
            }
            .sheet(isPresented: $editingProfile) { VehicleProfileView(vehicle: vehicle) }

            StatTile(title: "Engine Speed", value: obd.latest[.engineRPM].map { $0.formatted(.number.precision(.fractionLength(0))) },
                     unit: "RPM", color: Phosphor.fg, size: 78)
            HStack(spacing: 12) {
                StatTile(title: "Speed", value: speedMPH.map { String(format: "%.0f", $0) }, unit: "MPH", color: Phosphor.cyan)
                StatTile(title: "Boost", value: boost.map { String(format: "%.1f", $0) }, unit: "PSI", color: Phosphor.pink)
            }

            Panel(title: "Sources") {
                source("OBD-II", obdText, ok: obd.status == .streaming)
                source("GPS", gpsText, ok: gps.connected || phoneGPS.latest != nil)
                source("GoPro", goProText, ok: !goPro.cameras.isEmpty, color: goPro.recording ? Phosphor.err : Phosphor.fg)
                if !goPro.cameras.isEmpty {
                    Toggle("Record video with each run", isOn: $useGoPro).toggleStyle(BracketToggleStyle())
                }
                source("Baro", baroText, ok: recorder.barometer.pressureKPa != nil)
                source("Weather", weatherText, ok: recorder.weatherState == .got)
                Toggle("Fetch the weather for each run", isOn: $fetchWeather)
                    .toggleStyle(BracketToggleStyle())
                    .disabled(recorder.isRecording)
                Text("Sends only your location, rounded to about 1 km, to Open-Meteo.com at the start and end of a run.")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
            }

            guidePanel

            recordButton

            if let start = recorder.startedAt, recorder.isRecording {
                TimelineView(.periodic(from: start, by: 1)) { ctx in
                    PromptLine(text: Duration.seconds(ctx.date.timeIntervalSince(start)).formatted(.time(pattern: .minuteSecond))
                               + "  ·  \(recorder.engineRows) OBD rows  ·  \(recorder.trackPoints) GPS points", color: Phosphor.amber)
                        .monospacedDigit()
                }
            }
            if let e = recorder.error { PromptLine(text: e, color: Phosphor.err) }
            if recorder.saving {
                PromptLine(text: "Saving the run (waiting a few seconds for the weather)...", color: Phosphor.amber)
            } else if let saved = recorder.lastSaved, !recorder.isRecording {
                PromptLine(text: "Saved \(saved.lastPathComponent).", color: Phosphor.amber).id("dynoResult")
                if let run = sessions.sessions.first(where: { $0.folder.lastPathComponent == saved.lastPathComponent }) {
                    DynoResultCard(run: run)
                }
            }
            dynoFields
        }
    }

    private var recordButton: some View {
        Button(action: toggle) {
            HStack(spacing: 14) {
                Image(systemName: recorder.isRecording ? "stop.fill" : "circle.fill")
                    .font(.system(size: 26))
                Text(recorder.isRecording ? "STOP RUN" : "START RUN")
                    .font(.vt(40, relativeTo: .title))
                    .tracking(2)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .foregroundStyle(recorder.isRecording ? Phosphor.err : Phosphor.fg)
            .glow(recorder.isRecording ? Phosphor.err : Phosphor.fg, radius: 6, opacity: 0.7)
            .background((recorder.isRecording ? Phosphor.err : Phosphor.fg).opacity(0.1))
            .overlay(Rectangle().stroke(recorder.isRecording ? Phosphor.err : Phosphor.fg, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recorder.isRecording ? "Stop recording" : "Start recording")
    }

    private var speedMPH: Double? {
        if let k = obd.latest[.vehicleSpeed] { return k / 1.609344 }
        if let s = (gps.point ?? phoneGPS.latest)?.speed { return s * 2.236936 }
        return nil
    }

    private var boost: Double? {
        guard let map = obd.latest[.map] else { return nil }
        return (map - (obd.latest[.baro] ?? 101.325)) * EngineLog.psiPerKPa
    }

    private var obdText: String {
        switch obd.status {
        case .disconnected: return "Not connected"
        case .connecting: return "Connecting"
        case .initializing: return "Talking to the car"
        case .streaming: return obd.name + ", " + String(format: "%.0f/s", obd.rate)
        case .failed(let why): return why
        }
    }

    /// The guided run: the steps with their state, and the next thing to do. Before a run it shows the plan.
    private var guidePanel: some View {
        let g = recorder.guide
        return Panel(title: "Guided Run") {
            if g.wantCoasts || !recorder.isRecording {
                step("Coast 1", "70 to 30 MPH, clutch in", done: g.done(.coastOne), on: recorder.isRecording && g.next == .coastOne,
                     skipped: recorder.isRecording && !g.wantCoasts || !recorder.isRecording && !guideCoasts)
                step("Coast 2", "same road, other way", done: g.done(.coastTwo), on: recorder.isRecording && g.next == .coastTwo,
                     skipped: recorder.isRecording && !g.wantCoasts || !recorder.isRecording && !guideCoasts)
            }
            step("Pull", "one gear, floored to redline", done: g.done(.pull), on: recorder.isRecording && g.next == .pull, skipped: false)
            if recorder.isRecording {
                PromptLine(text: g.prompt, color: Phosphor.hi)
                if let r = g.lastResult { PromptLine(text: r, color: Phosphor.amber) }
            } else {
                Toggle("Guide two coasts for drag and rolling resistance", isOn: $guideCoasts).toggleStyle(BracketToggleStyle())
                Text(guideCoasts
                     ? "Start the run, then follow the prompts here. Coasts first, while the road is clear, then the pull. "
                       + "It takes about 5 minutes on a flat, straight road you can drive both ways."
                     : "Start the run, then do one pull: floor it in one gear from about 2,500 RPM to redline on a flat, straight road.")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
                if let r = g.lastResult, recorder.lastSaved != nil { PromptLine(text: "Last run: " + r, color: Phosphor.amber) }
            }
        }
    }

    private func step(_ title: String, _ detail: String, done: Bool, on: Bool, skipped: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(done ? "[ OK ]" : on ? "[ >> ]" : "[ -- ]")
                .foregroundStyle(done ? Phosphor.fg : on ? Phosphor.amber : Phosphor.dim)
            Text(title).foregroundStyle(skipped ? Phosphor.dim : Phosphor.hi).frame(width: 84, alignment: .leading)
            Text(skipped ? "skipped" : detail).foregroundStyle(Phosphor.mut).font(.vtSmall)
                .frame(maxWidth: .infinity, alignment: .trailing).multilineTextAlignment(.trailing)
        }
        .font(.vtBody)
        .accessibilityElement(children: .combine)
    }

    /// Which of the dyno's fields this setup will fill, and from what. The dyno picks the best source for each.
    private var dynoFields: some View {
        let obdOn = obd.status == .streaming, gpsOn = gps.connected || phoneGPS.latest != nil
        let baroOn = PhoneBarometer.available, wxOn = fetchWeather
        let prof = VehicleProfiles.profile(for: vehicle)
        let rows: [(String, String?)] = [
            ("RPM, pedal, boost", obdOn ? "OBD-II" : nil),
            ("Speed", gps.connected ? gps.name : obdOn ? "OBD-II" : gpsOn ? "iPhone GPS" : nil),
            ("Air temp", obdOn ? "car sensor, else weather" : wxOn ? "weather" : nil),
            ("Pressure", obdOn ? "car baro, else iPhone" : baroOn ? "iPhone barometer" : wxOn ? "weather" : nil),
            ("Humidity, wind", wxOn ? "weather" : gpsOn ? "dyno's lookup" : nil),
            ("Heading, grade", gpsOn ? (baroOn ? "GPS + barometer" : "GPS") : nil),
            ("Weight", prof?.curbWeightLb != nil ? (obdOn ? "profile + fuel level" : "profile") : nil),
            ("Rolling resistance", guideCoasts ? "coasts" : nil),
            ("Drag", guideCoasts ? "two-way coasts" : prof?.dragCoefficient != nil ? "profile" : nil),
        ]
        return Panel(title: "What the Dyno Gets") {
            ForEach(rows.indices, id: \.self) { i in
                let r = rows[i]
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(r.1 == nil ? "[ -- ]" : "[ OK ]").foregroundStyle(r.1 == nil ? Phosphor.dim : Phosphor.fg)
                    Text(r.0).foregroundStyle(Phosphor.hi)
                    Text(r.1 ?? "typed in the dyno").foregroundStyle(r.1 == nil ? Phosphor.dim : Phosphor.mut).font(.vtSmall)
                        .frame(maxWidth: .infinity, alignment: .trailing).multilineTextAlignment(.trailing)
                }
                .font(.vtBody)
                .accessibilityElement(children: .combine)
            }
            Text("Connect what you have; anything missing is typed in the dyno instead.")
                .font(.vtCaption).foregroundStyle(Phosphor.mut)
        }
    }

    /// The car's live fuel level as the hint when OBD-II reports one, else an example.
    private var fuelPrompt: String {
        obd.latest[.fuelLevel].map { String(format: "car: %.0f", $0) } ?? "e.g. 50"
    }

    private var profileText: String {
        guard !editingProfile, let p = VehicleProfiles.profile(for: vehicle) else { return "Car details" }
        var parts: [String] = []
        if let w = p.curbWeightLb { parts.append("\(Int(w + (p.driverCargoLb ?? 0))) lb") }
        if let c = p.dragCoefficient { parts.append(String(format: "Cd %.2f", c)) }
        return parts.isEmpty ? "Car details" : "Car details: " + parts.joined(separator: ", ")
    }

    private var baroText: String {
        guard PhoneBarometer.available else { return "Not on this iPhone" }
        guard let p = recorder.barometer.pressureKPa else { return recorder.isRecording ? "Waiting" : "Starts with the run" }
        return String(format: "%.1f hPa", p * 10)
    }

    private var weatherText: String {
        switch recorder.weatherState {
        case .off: return fetchWeather ? "Fetched with the run" : "Off: the dyno can look it up later"
        case .waitingForFix: return "Waiting for a GPS fix"
        case .fetching: return "Fetching"
        case .failed: return "No signal: the dyno can look it up later"
        case .got:
            guard let w = recorder.weather else { return "Fetched" }
            var parts: [String] = []
            if let t = w.temperatureC { parts.append(String(format: "%.0f °F", t * 9 / 5 + 32)) }
            if let h = w.humidity { parts.append(String(format: "%.0f%%", h)) }
            if let s = w.windSpeedMPH {
                parts.append(String(format: "wind %.0f MPH", s) + (w.windFromDeg.map { String(format: " from %.0f°", $0) } ?? ""))
            }
            return parts.joined(separator: ", ")
        }
    }

    /// "Recording 2 of 2", "2 paired, record with each run", "None paired".
    private var goProText: String {
        let cams = goPro.autoCameras
        if goPro.cameras.isEmpty { return "None paired (Devices tab)" }
        if goPro.runOn {
            if goPro.paused { return "Paused" }
            let rec = cams.filter { $0.state == .recording }.count
            let note = cams.first { !$0.note.isEmpty && $0.state != .recording }?.note
            return "Recording \(rec) of \(cams.count)" + (note.map { ". " + $0 } ?? "")
        }
        return cams.isEmpty ? "\(goPro.cameras.count) paired, none set to record" : "\(cams.count) ready, connect when the run starts"
    }

    private var gpsText: String {
        if gps.connected { return "\(gps.name), " + String(format: "%.0f Hz", gps.rate) + (gps.battery.map { ", \($0)%" } ?? "") }
        if phoneGPS.latest != nil { return "iPhone, 1 Hz" + (phoneGPS.accuracy.map { String(format: ", ±%.0f m", $0) } ?? "") }
        return "Waiting for a fix"
    }

    private func toggle() {
        if recorder.isRecording { recorder.stop() } else { recorder.start(vehicle: vehicle, useGoPro: useGoPro, fetchWeather: fetchWeather, guideCoasts: guideCoasts) }
    }

    private func addCar() {
        let name = Garage.clean(newCar)
        guard !name.isEmpty else { return }
        let cars = Garage.cars(garage, current: vehicle)
        if let same = cars.first(where: { Garage.same($0, name) }) {
            vehicle = same
        } else {
            garage = Garage.join(cars + [name])
            vehicle = name
        }
    }

    private func source(_ title: String, _ detail: String, ok: Bool, color: Color = Phosphor.fg) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(ok ? "[ OK ]" : "[ -- ]").foregroundStyle(ok ? color : Phosphor.dim)
            Text(title).foregroundStyle(Phosphor.hi).frame(width: 64, alignment: .leading)
            Text(detail).foregroundStyle(ok ? Phosphor.mut : Phosphor.dim).font(.vtSmall)
                .frame(maxWidth: .infinity, alignment: .trailing).multilineTextAlignment(.trailing)
        }
        .font(.vtBody)
        .accessibilityElement(children: .combine)
    }
}
