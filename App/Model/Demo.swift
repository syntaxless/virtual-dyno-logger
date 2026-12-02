import DynoLoggerCore
import Foundation
import TurboloserKit

/// Screenshot mode. Bluetooth does not work in the iOS Simulator, so App Store screenshots need made-up devices and
/// data. Launch with the argument `-demo` (Xcode: Product > Scheme > Edit Scheme > Run > Arguments) and the app shows a
/// connected OBD-II adapter, RaceBox and GoPro streaming a simulated 3rd-gear pull on a loop, plus three saved runs.
/// Recording works and writes real files from the simulated data. Add `-demoRecording` as well to start recording
/// at launch, `-demoTab runs` (or record, dyno, devices, profile) to open on that tab, and `-demoResult` to show the newest run's
/// Dyno Result card on the Record screen, as right after a run. The saved runs are worked out by the bundled dyno at launch,
/// one after another, so Runs shows their peaks and pulls and the Dyno tab shows the newest. Nothing here runs without the argument, and it never touches Bluetooth or asks for Location.
@MainActor
enum Demo {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-demo")
    static let startsRecording = ProcessInfo.processInfo.arguments.contains("-demoRecording")
    static let showsResult = isOn && ProcessInfo.processInfo.arguments.contains("-demoResult")
    static let startTab: String? = {
        let a = ProcessInfo.processInfo.arguments
        guard isOn, let i = a.firstIndex(of: "-demoTab"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }()

    private static var timer: Timer?

    static let devices: [(name: String, kind: DeviceKind, rssi: Int, connected: Bool)] = [
        ("OBDLink CX", .obd, -48, true),
        ("RaceBox Mini S 1234", .raceBox, -55, true),
        ("vLinker MC-IOS", .obd, -83, false),
        ("DRAGY-7F21", .dragy, -77, false),
    ]

    static func start(ble: BLEManager, recorder: Recorder, sessions: SessionStore, dyno: DynoBridge) {
        guard isOn, timer == nil else { return }
        seed(sessions)
        Task { await workOut(sessions: sessions, dyno: dyno, recorder: recorder) }
        ble.goPro.simulate(name: "GoPro HERO12 Black")
        ble.gps.simulate(name: "RaceBox Mini S 1234", kind: .raceBox)
        let t0 = Date()
        let pos = Position()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now = Date()
                let s = Pull.sample(at: now.timeIntervalSince(t0))
                ble.obd.demoFeed(OBDReading(date: now, values: s.obd), rate: 18 + 2 * sin(now.timeIntervalSince(t0) / 3))
                let v = s.kmh / 3.6, heading = 75.0 * .pi / 180
                pos.lat += v * 0.05 * cos(heading) / 111_320
                pos.lon += v * 0.05 * sin(heading) / (111_320 * cos(pos.lat * .pi / 180))
                ble.gps.simulate(GPSFix(time: now, latitude: pos.lat, longitude: pos.lon, altitude: 562, speed: v, course: 75,
                                        satellites: 21, dop: 0.6), battery: 87)
            }
        }
        if startsRecording {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                recorder.start(vehicle: UserDefaults.standard.string(forKey: "vehicle") ?? "Golf R", useGoPro: true)
            }
        }
    }

    /// Runs every saved run without a dyno result through the dyno, oldest first, and leaves the newest on the page.
    private static func workOut(sessions: SessionStore, dyno: DynoBridge, recorder: Recorder) async {
        let wait = { (seconds: Double) in try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        for run in sessions.sessions.reversed() where run.summary?.dyno == nil {
            dyno.open(run, show: false)
            for _ in 0..<150 where !dyno.worked && dyno.loadError == nil { await wait(0.1) }
            await wait(2.5)   // the page's weather lookup re-renders, and the bridge saves a second after the last change
        }
        guard let newest = sessions.sessions.first else { return }
        if dyno.runName != newest.name { dyno.open(newest, show: false) }
        if showsResult { recorder.demoShowSaved(newest.folder) }
        // The Dyno tab's shot: the page puts the four peak tiles first, which fill a phone screen, so bring the chart up.
        if startTab == "dyno" {
            for _ in 0..<150 where !dyno.worked && dyno.loadError == nil { await wait(0.1) }
            await wait(1)
            _ = try? await dyno.webView.evaluateJavaScript("document.querySelector('fieldset.run')?.scrollIntoView({block: 'start'})")
        }
    }

    private final class Position {
        var lat = 36.2015, lon = -115.0931
    }

    /// Three earlier runs, written as real session folders, so the Runs tab and its Share buttons have something to show.
    private static func seed(_ store: SessionStore) {
        if UserDefaults.standard.string(forKey: "vehicle")?.isEmpty ?? true {
            UserDefaults.standard.set("Golf R", forKey: "vehicle")
        }
        if UserDefaults.standard.string(forKey: Garage.key)?.isEmpty ?? true {
            UserDefaults.standard.set(Garage.join(["Golf R", "GTI"]), forKey: Garage.key)
            VehicleProfiles.save(VehicleProfile(curbWeightLb: 3_400, driverCargoLb: 200, tankGallons: 14.5,
                                                dragCoefficient: 0.32, frontalAreaM2: 2.2), for: "Golf R")
            VehicleProfiles.save(VehicleProfile(curbWeightLb: 3_150, driverCargoLb: 180), for: "GTI")
        }
        guard store.sessions.isEmpty else { return }
        let day: TimeInterval = 86_400
        let runs: [(String, TimeInterval, Double, Bool)] = [
            ("Golf R", -0.2 * day, 42, true), ("Golf R", -1.1 * day, 36, false), ("GTI", -6.3 * day, 28, false),
        ]
        for (vehicle, ago, length, goPro) in runs {
            let start = Date().addingTimeInterval(ago)
            var engine: [EngineSample] = [], track: [TrackPoint] = []
            var lat = 36.2015, lon = -115.0931
            for i in 0..<Int(length * 18) {
                let t = Double(i) / 18
                let s = Pull.sample(at: t)
                engine.append(EngineSample(time: t, rpm: s.obd[.engineRPM]!, speedKmh: s.kmh, pedalRaw: s.obd[.pedalD],
                                           mapKPa: s.obd[.map], baroKPa: s.obd[.baro], ambientC: s.obd[.ambientTemp]))
            }
            for i in 0..<Int(length * 25) {
                let t = Double(i) / 25, v = Pull.sample(at: t).kmh / 3.6
                lat += v * 0.04 * cos(1.31) / 111_320
                lon += v * 0.04 * sin(1.31) / 92_000
                track.append(TrackPoint(time: start.addingTimeInterval(t), latitude: lat, longitude: lon, altitude: 562,
                                        speed: v, course: 75))
            }
            let summary = SessionSummary(vehicle: vehicle, start: start, end: start.addingTimeInterval(length),
                                         engineRows: engine.count, trackPoints: track.count, trackSource: "RaceBox Mini S 1234",
                                         obdAdapter: "OBDLink CX", pedalSource: .pedal, goProRecorded: goPro)
            try? SessionFiles.write(to: store.root, summary: summary, engine: engine, track: track)
        }
        store.reload()
    }

    /// A 3rd-gear pull on a 16 s loop: cruise, floor it from 2,600 to 7,000 RPM, lift and slow down again. Each loop's
    /// pull takes a little longer or shorter, so a run's pulls give slightly different numbers, as real ones do.
    enum Pull {
        static func sample(at time: TimeInterval) -> (obd: [OBDPID: Double], kmh: Double) {
            let t = time.truncatingRemainder(dividingBy: 16)
            let pull = 7 + [0, 0.25, 0.1][Int(time / 16) % 3]
            let rpm: Double, pedal: Double, boostKPa: Double
            switch t {
            case ..<3:
                rpm = 2600 + 20 * sin(t * 2); pedal = 24; boostKPa = -38
            case ..<(3 + pull):
                let x = (t - 3) / pull
                rpm = 2600 + 4400 * pow(x, 0.9)
                pedal = 80
                boostKPa = min(1, x * 3) * (148 - 18 * max(0, x - 0.6))   // spools by a third of the way, tapers at the top
            default:
                let x = (t - 3 - pull) / (13 - pull)
                rpm = 7000 - 4400 * (1 - pow(1 - x, 2)); pedal = 15; boostKPa = -70 + 30 * x
            }
            let kmh = (rpm / 43.75).rounded()
            let baro = 94.0
            return ([.engineRPM: rpm.rounded(), .vehicleSpeed: kmh, .pedalD: pedal, .map: (baro + boostKPa).rounded(),
                     .baro: baro, .ambientTemp: 21], kmh)
        }
    }
}
