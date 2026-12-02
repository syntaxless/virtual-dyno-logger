import Foundation

/// What one recording leaves on disk: a folder per run holding the engine log, the GPS track and a summary.
///
///     GolfR_2026-10-10_170503/
///       GolfR_2026-10-10_170503.csv   -> Virtual Dyno "Cobb Accessport log" box
///       GolfR_2026-10-10_170503.gpx   -> Virtual Dyno "RaceBox, Dragy or GPX" box (and video-overlay)
///       session.json                  -> start time, devices, GoPro state
///
/// The dyno names its Print image after the log ("<name>_VirtualDyno.jpg"), so the vehicle name leads.
public struct SessionSummary: Codable, Equatable, Sendable {
    public var vehicle: String
    public var start: Date
    public var end: Date
    public var engineRows: Int
    public var trackPoints: Int
    public var trackSource: String?
    public var obdAdapter: String?
    public var pedalSource: PedalSource?
    public var goProRecorded: Bool
    /// Open-Meteo snapshots taken at the start and end of the run (empty when the phone had no signal or the person
    /// turned weather off).
    public var weather: [WeatherSnapshot]
    /// Whether the iPhone's barometer was recorded.
    public var phoneBarometer: Bool
    /// The vehicle profile typed in the app for this vehicle, as it was when the run was recorded.
    public var vehicleProfile: VehicleProfile?
    /// The Accessport log attached to this run, if any.
    public var accessport: AttachedLog?
    /// What the Virtual Dyno (the app's Dyno tab) made of this run, with the settings it last showed.
    public var dyno: DynoPeaks?
    /// True for a run the app was closed or crashed in the middle of, saved from its run journal on the next launch
    /// (RunRecovery). It ends at its last reading.
    public var interrupted: Bool?
    /// The dyno's Car & Conditions fields for this run and where each value came from (log, GPS, weather, coast-down,
    /// garage, typed or default), as it last showed them.
    public var dynoFields: [DynoField]?
    /// The dyno's coast-down line for this run (what it fitted, or why it did not), if it found a coast.
    public var dynoCoast: String?
    /// The fuel level (%) typed on the Record screen, kept only when the car did not report one over OBD-II (PID 0x2F),
    /// whose per-row reading in the log is better. The Dyno tab puts it in the dyno's Fuel Level field.
    public var fuelPercent: Double?
    /// The fuel in the tank for this run as typed on the Record screen: an octane (91, 93) or blend (E30, E85). A label to tell
    /// runs apart; the dyno uses an E blend for the fuel's weight and shows the label in the chart's conditions line.
    public var fuelGrade: String?
    /// Distance, speed and the timed runs Dragon Drive finds in a drive (0-60, 60-130, 1/8 and 1/4 mile), worked out from
    /// the GPS track with TurboloserKit's DriveStats, the same code as Dragon Drive's. Nil until worked out (runs saved
    /// before 1.2 build 9 get it the first time the Runs list loads them).
    public var drive: DriveFigures?
    /// Whether the owner added this run to Dragon Drive as a drive (its route on the Routes map): "sent", or "deleted"
    /// once Dragon Drive says it was deleted there (it is never sent again). Nil: never sent.
    public var dragonDrive: String?
    /// Every full-throttle pull the dyno found in the run, each with its own peaks and its place in the run, as it last
    /// worked the run out (`dyno` is the one it showed). Nil before the dyno has seen the run.
    public var pulls: [PullResult]?

    /// One pull's dyno result. `start` and `end` are seconds from the start of the log (the run's start), which places it
    /// on the run's route. A pull the dyno did not show uses the shown pull's GPS heading and weather.
    public struct PullResult: Codable, Equatable, Sendable, Identifiable {
        public var pull: Int
        public var from: Double
        public var to: Double
        public var start: Double
        public var end: Double
        public var hp: Double
        public var hpAt: Double
        public var torque: Double?
        public var torqueAt: Double?
        public var wheelHP: Double
        public var boost: Double?
        public var id: Int { pull }
        public init(pull: Int, from: Double, to: Double, start: Double, end: Double, hp: Double, hpAt: Double, torque: Double?,
                    torqueAt: Double?, wheelHP: Double, boost: Double?) {
            self.pull = pull
            self.from = from
            self.to = to
            self.start = start
            self.end = end
            self.hp = hp
            self.hpAt = hpAt
            self.torque = torque
            self.torqueAt = torqueAt
            self.wheelHP = wheelHP
            self.boost = boost
        }

        /// The dyno's peaks message carries `all`: [{pull, lo, hi, t0, t1, hp, hpAt, tq, tqAt, whp, boost}].
        public static func list(fromMessage m: [String: Any]) -> [PullResult] {
            guard let all = m["all"] as? [[String: Any]] else { return [] }
            return all.compactMap { x in
                let n = { (k: String) -> Double? in (x[k] as? NSNumber)?.doubleValue }
                guard let p = n("pull"), let hp = n("hp"), let w = n("whp"), hp.isFinite, w.isFinite else { return nil }
                return PullResult(pull: Int(p), from: n("lo") ?? 0, to: n("hi") ?? 0, start: n("t0") ?? 0, end: n("t1") ?? 0, hp: hp,
                                  hpAt: n("hpAt") ?? 0, torque: n("tq"), torqueAt: n("tqAt"), wheelHP: w, boost: n("boost"))
            }
        }

        /// "390 HP · 360 LB-FT"
        public var short: String {
            "\(Int(hp.rounded())) HP" + (torque.map { " · \(Int($0.rounded())) LB-FT" } ?? "")
        }

        /// "3,000-6,800 RPM, 1:23 into the run"
        public func range(axis: String) -> String {
            let f = NumberFormatter()
            f.locale = Locale(identifier: "en_US")   // like the dyno's own "3,000-6,800 RPM"
            f.numberStyle = .decimal
            f.maximumFractionDigits = 0
            let s = Int(start.rounded())
            return (f.string(from: from as NSNumber) ?? "") + "-" + (f.string(from: to as NSNumber) ?? "") + " " + axis
                + String(format: ", %d:%02d into the run", s / 60, s % 60)
        }
    }

    /// A run's drive numbers, in SI units (metres, seconds, m/s), as Dragon Drive's stats give them. A timed run that did
    /// not happen in the run is nil.
    public struct DriveFigures: Codable, Equatable, Sendable {
        public var distance: Double
        public var moving: Double
        public var topSpeed: Double
        public var zeroTo60: Double?
        public var sixtyTo130: Double?
        public var eighth: Double?
        public var quarter: Double?
        /// Speed at the 1/4 mile line, m/s.
        public var quarterTrap: Double?
        public init(distance: Double, moving: Double, topSpeed: Double, zeroTo60: Double? = nil, sixtyTo130: Double? = nil,
                    eighth: Double? = nil, quarter: Double? = nil, quarterTrap: Double? = nil) {
            self.distance = distance
            self.moving = moving
            self.topSpeed = topSpeed
            self.zeroTo60 = zeroTo60
            self.sixtyTo130 = sixtyTo130
            self.eighth = eighth
            self.quarter = quarter
            self.quarterTrap = quarterTrap
        }

        /// "2.4 mi"
        public var distanceText: String { String(format: "%.1f mi", distance / 1609.344) }

        /// The timed runs it has, for one line: "0-60 4.3 s · 1/4 mi 11.7 s @ 142 MPH · 60-130 6.1 s".
        public var runsText: String {
            var parts: [String] = []
            if let t = zeroTo60 { parts.append(String(format: "0-60 %.1f s", t)) }
            if let t = quarter {
                parts.append(String(format: "1/4 mi %.1f s", t) + (quarterTrap.map { String(format: " @ %.0f MPH", $0 / 0.44704) } ?? ""))
            } else if let t = eighth { parts.append(String(format: "1/8 mi %.1f s", t)) }
            if let t = sixtyTo130 { parts.append(String(format: "60-130 %.1f s", t)) }
            return parts.joined(separator: " · ")
        }
    }

    /// The peaks of the pull the dyno showed. `axis` is "RPM", or "MPH" for a GPS-only run.
    public struct DynoPeaks: Codable, Equatable, Sendable {
        public var pull: Int
        public var pulls: Int
        public var axis: String
        public var hp: Double
        public var hpAt: Double
        public var torque: Double?
        public var torqueAt: Double?
        public var wheelHP: Double
        public var boost: Double?
        public init(pull: Int, pulls: Int, axis: String, hp: Double, hpAt: Double, torque: Double?, torqueAt: Double?,
                    wheelHP: Double, boost: Double?) {
            self.pull = pull
            self.pulls = pulls
            self.axis = axis
            self.hp = hp
            self.hpAt = hpAt
            self.torque = torque
            self.torqueAt = torqueAt
            self.wheelHP = wheelHP
            self.boost = boost
        }

        /// "390 HP · 360 LB-FT"
        public var short: String {
            "\(Int(hp.rounded())) HP" + (torque.map { " · \(Int($0.rounded())) LB-FT" } ?? "")
        }
    }

    public struct AttachedLog: Codable, Equatable, Sendable {
        public var file: String
        public var offset: TimeInterval
        public var method: AccessportMerge.Method
        public var matchError: Double?
        public init(file: String, offset: TimeInterval, method: AccessportMerge.Method, matchError: Double?) {
            self.file = file
            self.offset = offset
            self.method = method
            self.matchError = matchError
        }
    }

    public init(vehicle: String, start: Date, end: Date, engineRows: Int, trackPoints: Int, trackSource: String?,
                obdAdapter: String?, pedalSource: PedalSource?, goProRecorded: Bool,
                weather: [WeatherSnapshot] = [], phoneBarometer: Bool = false, vehicleProfile: VehicleProfile? = nil) {
        self.vehicle = vehicle
        self.start = start
        self.end = end
        self.engineRows = engineRows
        self.trackPoints = trackPoints
        self.trackSource = trackSource
        self.obdAdapter = obdAdapter
        self.pedalSource = pedalSource
        self.goProRecorded = goProRecorded
        self.weather = weather
        self.phoneBarometer = phoneBarometer
        self.vehicleProfile = vehicleProfile
    }

    // session.json files written by 1.0 have neither key.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vehicle = try c.decode(String.self, forKey: .vehicle)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decode(Date.self, forKey: .end)
        engineRows = try c.decode(Int.self, forKey: .engineRows)
        trackPoints = try c.decode(Int.self, forKey: .trackPoints)
        trackSource = try c.decodeIfPresent(String.self, forKey: .trackSource)
        obdAdapter = try c.decodeIfPresent(String.self, forKey: .obdAdapter)
        pedalSource = try c.decodeIfPresent(PedalSource.self, forKey: .pedalSource)
        goProRecorded = try c.decode(Bool.self, forKey: .goProRecorded)
        weather = try c.decodeIfPresent([WeatherSnapshot].self, forKey: .weather) ?? []
        phoneBarometer = try c.decodeIfPresent(Bool.self, forKey: .phoneBarometer) ?? false
        vehicleProfile = try c.decodeIfPresent(VehicleProfile.self, forKey: .vehicleProfile)
        accessport = try c.decodeIfPresent(AttachedLog.self, forKey: .accessport)
        dyno = try c.decodeIfPresent(DynoPeaks.self, forKey: .dyno)
        interrupted = try c.decodeIfPresent(Bool.self, forKey: .interrupted)
        dynoFields = try c.decodeIfPresent([DynoField].self, forKey: .dynoFields)
        dynoCoast = try c.decodeIfPresent(String.self, forKey: .dynoCoast)
        fuelPercent = try c.decodeIfPresent(Double.self, forKey: .fuelPercent)
        fuelGrade = try c.decodeIfPresent(String.self, forKey: .fuelGrade)
        drive = try c.decodeIfPresent(DriveFigures.self, forKey: .drive)
        dragonDrive = try c.decodeIfPresent(String.self, forKey: .dragonDrive)
        pulls = try c.decodeIfPresent([PullResult].self, forKey: .pulls)
    }
}

public enum SessionFiles {
    /// "Golf R" at 2026-10-10 17:05:03 local -> "GolfR_2026-10-10_170503".
    public static func baseName(vehicle: String, start: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        let v = vehicle.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return (v.isEmpty ? "Run" : v) + "_" + f.string(from: start)
    }

    /// Writes the session folder under `root` and returns it. Files with no data are left out.
    @discardableResult
    public static func write(to root: URL, summary: SessionSummary, engine: [EngineSample], track: [TrackPoint]) throws -> URL {
        let name = baseName(vehicle: summary.vehicle, start: summary.start)
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !engine.isEmpty {
            try EngineLog.csv(engine, pedalSource: summary.pedalSource ?? .pedal, weather: summary.weather, start: summary.start,
                              vehicle: summary.vehicleProfile)
                .write(to: dir.appendingPathComponent(name + ".csv"), atomically: true, encoding: .utf8)
        }
        if !track.isEmpty {
            try GPX.document(track, name: name)
                .write(to: dir.appendingPathComponent(name + ".gpx"), atomically: true, encoding: .utf8)
        }
        try writeSummary(summary, to: dir)
        return dir
    }

    public static func writeSummary(_ summary: SessionSummary, to dir: URL) throws {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(summary).write(to: dir.appendingPathComponent("session.json"))
    }

    /// Reads the run's session.json, lets `change` edit it, and writes it back (only when something changed).
    public static func updateSummary(in dir: URL, _ change: (inout SessionSummary) -> Void) throws {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let old = try dec.decode(SessionSummary.self, from: Data(contentsOf: dir.appendingPathComponent("session.json")))
        var new = old
        change(&new)
        if new != old { try writeSummary(new, to: dir) }
    }

    /// Attaches an Accessport log to a saved run. The run's own OBD-II log moves to `sources/<name>_obd.csv` and the
    /// Accessport's file is kept beside it as it was; the merged log takes the run's `<name>.csv`, which is the file
    /// for the dyno. Attaching again starts from the kept OBD-II log, so it never merges a merge.
    @discardableResult
    public static func attachAccessport(_ text: String, fileName: String, to dir: URL) throws -> AccessportMerge.Result {
        let fm = FileManager.default
        let name = dir.lastPathComponent
        let src = dir.appendingPathComponent("sources", isDirectory: true)
        let kept = src.appendingPathComponent(name + "_obd.csv"), live = dir.appendingPathComponent(name + ".csv")
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var summary = try? dec.decode(SessionSummary.self, from: Data(contentsOf: dir.appendingPathComponent("session.json")))
        var obd: String?
        if fm.fileExists(atPath: kept.path) { obd = try String(contentsOf: kept, encoding: .utf8) }
        else if fm.fileExists(atPath: live.path) { obd = try String(contentsOf: live, encoding: .utf8) }
        var track: [(time: TimeInterval, speed: Double)] = []
        if let s = summary, let g = try? String(contentsOf: dir.appendingPathComponent(name + ".gpx"), encoding: .utf8) {
            track = GPX.speeds(g, start: s.start)
        }
        let r = try AccessportMerge.merge(accessport: text, obdLog: obd, track: track, summary: summary)
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: kept.path), fm.fileExists(atPath: live.path) { try fm.moveItem(at: live, to: kept) }
        let safe = fileName.replacingOccurrences(of: "/", with: "_")
        try text.write(to: src.appendingPathComponent("accessport_" + safe), atomically: true, encoding: .utf8)
        try r.csv.write(to: live, atomically: true, encoding: .utf8)
        if summary != nil {
            summary!.accessport = SessionSummary.AttachedLog(file: safe, offset: r.offset, method: r.method, matchError: r.matchError)
            try writeSummary(summary!, to: dir)
        }
        return r
    }

    /// Takes the Accessport log off a run: the run's own OBD-II log goes back to `<name>.csv`.
    public static func detachAccessport(from dir: URL) throws {
        let fm = FileManager.default, name = dir.lastPathComponent
        let src = dir.appendingPathComponent("sources", isDirectory: true)
        let kept = src.appendingPathComponent(name + "_obd.csv"), live = dir.appendingPathComponent(name + ".csv")
        if fm.fileExists(atPath: live.path) { try fm.removeItem(at: live) }
        if fm.fileExists(atPath: kept.path) { try fm.moveItem(at: kept, to: live) }
        try? fm.removeItem(at: src)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if var s = try? dec.decode(SessionSummary.self, from: Data(contentsOf: dir.appendingPathComponent("session.json"))) {
            s.accessport = nil
            try writeSummary(s, to: dir)
        }
    }
}
