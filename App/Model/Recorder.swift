import DynoLoggerCore
import Foundation
import TurboloserKit
import UIKit

/// Records a run: collects OBD readings and GPS fixes between Start and Stop, starts and stops the GoPro with it, and
/// writes the session folder the Virtual Dyno reads.
///
/// Every reading also goes to a run journal on disk as it arrives (TurboloserKit's RunJournal, the same crash-safe file
/// Dragon Drive records into), so a run survives the app being closed from the app switcher, ended by iOS or crashing:
/// the next launch saves it as a session marked `interrupted`, ending at its last reading.
@MainActor
final class Recorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var engineRows = 0
    @Published private(set) var trackPoints = 0
    @Published private(set) var lastSaved: URL?

    /// Screenshot mode (Demo, `-demoResult`): shows a saved run's result card, as if it had just been recorded.
    func demoShowSaved(_ folder: URL) {
        guard Demo.isOn, !isRecording else { return }
        lastSaved = folder
    }
    @Published private(set) var saving = false
    @Published var error: String?
    /// The latest weather snapshot of this run (or the last run), for the Record screen.
    @Published private(set) var weather: WeatherSnapshot?
    @Published private(set) var weatherState: WeatherState = .off

    enum WeatherState: Equatable { case off, waitingForFix, fetching, got, failed }

    let barometer = PhoneBarometer()
    /// The guided run: which steps are done and what to do next, worked out from the run so far every second.
    @Published private(set) var guide = RunGuide(pulls: [], coasts: [])
    private var guideTask: Task<Void, Never>?

    private let ble: BLEManager
    private let phoneGPS: PhoneGPS
    private let sessions: SessionStore
    private var engine: [EngineSample] = []
    private var externalTrack: [TrackPoint] = []
    private var phoneTrack: [TrackPoint] = []
    private var usedGoPro = false
    private var startWeather: Task<WeatherSnapshot?, Never>?
    /// The run in progress on disk. Written about once a second at RaceBox rates (25 readings).
    private let journal = RunJournal.standard("RunJournal", flushEvery: 25)
    private var journalMeta = Data()

    init(ble: BLEManager, phoneGPS: PhoneGPS, sessions: SessionStore) {
        self.ble = ble
        self.phoneGPS = phoneGPS
        self.sessions = sessions
        ble.obd.onReading = { [weak self] r in self?.take(r) }
        ble.gps.onFix = { [weak self] f in MainActor.assumeIsolated { self?.takeExternal(TrackPoint(f)) } }
        phoneGPS.onPoint = { [weak self] p in self?.takePhone(p) }
        if !Demo.isOn { phoneGPS.start() }   // warm up the fix before the first run
        // The lock screen's End button (RunActivity.swift).
        NotificationCenter.default.addObserver(forName: RunActivityAttributes.endCommand, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        // Force the journal to disk when the app leaves the screen or is about to end.
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if self?.isRecording == true { self?.journal.flush() } }
            }
        }
        recoverInterrupted()
    }

    /// Puts the run on the lock screen and in the Dynamic Island, or takes it off.
    private func syncLiveActivity() {
        var parts: [String] = []
        if ble.obd.status == .streaming { parts.append("OBD-II") }
        parts.append(ble.gps.connected ? ble.gps.name : "iPhone GPS")
        if usedGoPro { parts.append(ble.goPro.paused ? "GoPro paused" : "GoPro") }
        LiveRun.shared.sync(on: isRecording, vehicle: UserDefaults.standard.string(forKey: "vehicle") ?? "",
                            start: startedAt ?? Date(),
                            state: .init(sources: parts.joined(separator: " · "), step: guide.prompt))
    }

    /// fetchWeather: the "Fetch the weather for each run" switch on the Record screen (on by default).
    func start(vehicle: String, useGoPro: Bool, fetchWeather: Bool = true, guideCoasts: Bool = true) {
        guard !isRecording else { return }
        engine = []
        externalTrack = []
        phoneTrack = []
        engineRows = 0
        trackPoints = 0
        error = nil
        startedAt = Date()
        isRecording = true
        UIApplication.shared.isIdleTimerDisabled = true
        if !Demo.isOn { phoneGPS.beginRun(); barometer.start() }
        weather = nil
        weatherState = .off
        startWeather = fetchWeather && !Demo.isOn ? fetchWeatherHere() : nil
        // The GPS stays connected for the whole run, also off screen; the GoPros connect now and start recording.
        ble.gps.runHold = true
        usedGoPro = useGoPro && !ble.goPro.autoCameras.isEmpty
        if usedGoPro { Demo.isOn ? ble.goPro.simulateRun(true) : ble.goPro.run(on: true) }
        guide = RunGuide(pulls: [], coasts: [], wantCoasts: guideCoasts)
        guideTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.isRecording else { return }
                self.updateGuide()
                self.syncLiveActivity()
                self.updateJournalMeta()
            }
        }
        UserDefaults.standard.set(vehicle, forKey: "vehicle")
        if !Demo.isOn { beginJournal() }
        syncLiveActivity()
    }

    /// Distance so far in this run, metres, along the GPS track being recorded (for the car screen).
    var distanceSoFar: Double {
        let t = externalTrack.isEmpty ? phoneTrack : externalTrack
        guard t.count > 1 else { return 0 }
        var m = 0.0
        for i in 1..<t.count {
            m += DriveStats.distance(t[i - 1].latitude, t[i - 1].longitude, t[i].latitude, t[i].longitude)
        }
        return m
    }

    func stop() {
        guard isRecording, let start = startedAt else { return }
        isRecording = false
        UIApplication.shared.isIdleTimerDisabled = false
        if !Demo.isOn { phoneGPS.endRun() }
        journal.close()
        barometer.stop()
        guideTask?.cancel()
        updateGuide()
        ble.gps.runHold = false
        if usedGoPro { Demo.isOn ? ble.goPro.simulateRun(false) : ble.goPro.run(on: false) }
        syncLiveActivity()
        let first = startWeather, last = first == nil ? nil : fetchWeatherHere()
        startWeather = nil

        let external = !externalTrack.isEmpty
        let summary = self.summary(start: start, end: Date())
        let engine = self.engine, track = external ? externalTrack : phoneTrack, root = sessions.root
        guard !engine.isEmpty || !track.isEmpty else {
            journal.discard()
            error = "Nothing was recorded: no OBD-II or GPS data came in."
            return
        }
        let journal = self.journal
        saving = true
        Task {
            defer { saving = false }
            // The weather from the start of the run, and one more now (each gives up after a few seconds).
            var summary = summary
            let a = await first?.value, b = await last?.value
            summary.weather = [a, b].compactMap { $0 }.reduce(into: [WeatherSnapshot]()) { out, w in
                if !out.contains(where: { $0.time == w.time && $0.latitude == w.latitude && $0.longitude == w.longitude }) { out.append(w) }
            }
            do {
                let final = summary
                let url = try await Task.detached {
                    // Distance, speeds and the timed runs found in the run (the same numbers as Dragon Drive's).
                    var withDrive = final
                    withDrive.drive = RunDrive.figures(track)
                    return try SessionFiles.write(to: root, summary: withDrive, engine: engine, track: track)
                }.value
                lastSaved = url
                // Saved: the journal is no longer needed, unless a new run has started in it since.
                if journal.storedMeta(as: SessionSummary.self)?.start == start { journal.discard() }
                sessions.reload()
                // The dyno works the new run out in the background, so its peaks are saved with it for Runs and Siri.
                if let run = sessions.sessions.first(where: { $0.folder.lastPathComponent == url.lastPathComponent }) {
                    AppServices.shared.dyno.open(run, show: false)
                }
            } catch {
                self.error = "Could not save the session: \(error.localizedDescription)"
            }
        }
    }

    /// What Stop would save now. Also the journal's description of the run, so a recovered run has the same details.
    private func summary(start: Date, end: Date) -> SessionSummary {
        let external = !externalTrack.isEmpty
        var s = SessionSummary(
            vehicle: UserDefaults.standard.string(forKey: "vehicle") ?? "",
            start: start, end: end,
            engineRows: engine.count,
            trackPoints: external ? externalTrack.count : phoneTrack.count,
            trackSource: external ? ble.gps.name : (phoneTrack.isEmpty ? nil : "iPhone"),
            obdAdapter: engine.isEmpty ? nil : ble.obd.name,
            pedalSource: engine.isEmpty ? nil : ble.obd.pedalSource,
            goProRecorded: usedGoPro,
            phoneBarometer: engine.contains { $0.phoneBaroKPa != nil } || externalTrack.contains { $0.pressure != nil }
                || phoneTrack.contains { $0.pressure != nil },
            vehicleProfile: VehicleProfiles.profile(for: UserDefaults.standard.string(forKey: "vehicle") ?? "")
        )
        s.weather = weather.map { [$0] } ?? []
        // The fuel level typed on the Record screen, only when the car reported none (its own reading is per row).
        if !engine.contains(where: { $0.fuelPercent != nil }),
           let f = Double(UserDefaults.standard.string(forKey: RecordView.fuelKey) ?? ""), (0...100).contains(f) {
            s.fuelPercent = f
        }
        let grade = (UserDefaults.standard.string(forKey: RecordView.fuelGradeKey) ?? "").trimmingCharacters(in: .whitespaces)
        if !grade.isEmpty { s.fuelGrade = String(grade.prefix(20)) }
        return s
    }

    // MARK: run journal

    private func beginJournal() {
        guard let start = startedAt else { return }
        do {
            journalMeta = try JSONEncoder().encode(journalSummary(start))
            try journal.begin(meta: journalMeta)
        } catch {
            // The run still records in memory, as before; only the crash protection is missing.
            journalMeta = Data()
        }
    }

    /// The journal's description of the run: the summary without the counts, which RunRecovery works out from the
    /// readings, so it changes only when a device, the vehicle or the weather does.
    private func journalSummary(_ start: Date) -> SessionSummary {
        var s = summary(start: start, end: start)
        s.engineRows = 0
        s.trackPoints = 0
        s.phoneBarometer = false
        return s
    }

    /// Keeps the journal's description current (devices that connected after Start, the weather), once a second.
    private func updateJournalMeta() {
        guard let start = startedAt, journal.isOpen, let d = try? JSONEncoder().encode(journalSummary(start)),
              d != journalMeta else { return }
        journalMeta = d
        journal.updateMeta(d)
    }

    /// A run the app was closed or crashed in the middle of: save it from the journal as a session, as Stop would have.
    private func recoverInterrupted() {
        if Demo.isOn { return }
        let journal = self.journal, root = sessions.root
        Task { [weak self] in
            let saved = await Task.detached { () -> (URL, Date)? in
                guard let p = journal.pending() else { return nil }
                guard let meta = p.meta(as: SessionSummary.self),
                      let run = RunRecovery.run(meta: meta, records: p.records(as: RunRecord.self)) else {
                    // Nothing usable (or unreadable): drop it, unless a new run already replaced it.
                    if !journal.isOpen { journal.discard() }
                    return nil
                }
                guard let url = try? SessionFiles.write(to: root, summary: run.summary, engine: run.engine, track: run.track)
                else { return nil }
                return (url, meta.start)
            }.value
            guard let self, let saved else { return }
            let (url, start) = saved
            if journal.storedMeta(as: SessionSummary.self)?.start == start { journal.discard() }
            self.sessions.reload()
            if let run = self.sessions.sessions.first(where: { $0.folder.lastPathComponent == url.lastPathComponent }) {
                AppServices.shared.dyno.open(run, show: false)
            }
        }
    }

    private func take(_ r: OBDReading) {
        guard isRecording, let start = startedAt,
              let rpm = r.values[.engineRPM], let speed = r.values[.vehicleSpeed] else { return }
        engine.append(EngineSample(
            time: r.date.timeIntervalSince(start),
            rpm: rpm, speedKmh: speed,
            pedalRaw: r.values[.pedalD] ?? r.values[.throttle],
            mapKPa: r.values[.map], baroKPa: r.values[.baro], ambientC: r.values[.ambientTemp],
            phoneBaroKPa: barometer.pressureKPa, fuelPercent: r.values[.fuelLevel]
        ))
        journal.append(RunRecord(engine: engine[engine.count - 1]))
        engineRows = engine.count
    }

    private func takeExternal(_ p: TrackPoint) {
        guard isRecording else { return }
        let q = withBarometer(p)
        externalTrack.append(q)
        journal.append(RunRecord(gps: q))
        trackPoints = externalTrack.count
    }

    private func takePhone(_ p: TrackPoint) {
        guard isRecording else { return }
        let q = withBarometer(p)
        phoneTrack.append(q)
        journal.append(RunRecord(phone: q))
        if externalTrack.isEmpty { trackPoints = phoneTrack.count }
    }

    private func updateGuide() {
        guard let start = startedAt else { return }
        let scale = PedalScale(engine.compactMap(\.pedalRaw))
        let track = externalTrack.isEmpty ? phoneTrack : externalTrack
        // Drag over mass for the brake check, from the vehicle profile when there is one (else a 3,500 lb car).
        let p = VehicleProfiles.profile(for: UserDefaults.standard.string(forKey: "vehicle") ?? "")
        let kg = ((p?.curbWeightLb ?? 3300) + (p?.driverCargoLb ?? 200)) * 0.45359237
        let kap = 0.5 * 1.2 * (p?.dragCoefficient ?? 0.32) * (p?.frontalAreaM2 ?? 2.2) / kg
        guide = RunGuide(pulls: RunCheck.pulls(engine, scale: scale),
                         coasts: RunCheck.coasts(engine, scale: scale, track: track, start: start, kap: kap),
                         wantCoasts: guide.wantCoasts)
    }

    private func withBarometer(_ p: TrackPoint) -> TrackPoint {
        var p = p
        p.relativeAltitude = barometer.relativeAltitude
        p.pressure = barometer.pressureKPa.map { $0 * 10 }
        return p
    }

    /// Fetches the weather where the phone is, waiting up to 20 s for a first GPS fix (external GPS or the iPhone's).
    private func fetchWeatherHere() -> Task<WeatherSnapshot?, Never> {
        weatherState = .waitingForFix
        return Task { [weak self] in
            var fix: TrackPoint?
            for _ in 0..<40 {
                fix = self?.ble.gps.point ?? self?.phoneGPS.latest
                if fix != nil { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            guard let self else { return nil }
            guard let fix else {
                if self.weather == nil { self.weatherState = .failed }
                return nil
            }
            self.weatherState = .fetching
            let w = await WeatherService.current(latitude: fix.latitude, longitude: fix.longitude)
            if let w {
                self.weather = w
                self.weatherState = .got
            } else if self.weather == nil {
                self.weatherState = .failed
            } else {
                self.weatherState = .got
            }
            return w
        }
    }
}
