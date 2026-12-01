import Foundation

/// One line of the run journal (TurboloserKit's RunJournal, App/Model/Recorder.swift): exactly one of the three is set.
/// The journal keeps every reading of the run in progress on disk, so a run survives the app being closed or crashing.
public struct RunRecord: Codable, Equatable, Sendable {
    /// An OBD-II reading.
    public var engine: EngineSample?
    /// A fix from a Bluetooth GPS (RaceBox, NMEA).
    public var gps: TrackPoint?
    /// A fix from the iPhone's own GPS.
    public var phone: TrackPoint?

    public init(engine: EngineSample) { self.engine = engine }
    public init(gps: TrackPoint) { self.gps = gps }
    public init(phone: TrackPoint) { self.phone = phone }
}

/// Turns a run journal left by a closed or crashed app back into a session, the same way Stop would have.
public enum RunRecovery {
    public struct Run: Equatable, Sendable {
        public var summary: SessionSummary
        public var engine: [EngineSample]
        public var track: [TrackPoint]
    }

    /// `meta` is the summary the recorder kept in the journal while the run recorded (vehicle, start, devices,
    /// weather so far). Nil when nothing usable was recorded.
    public static func run(meta: SessionSummary, records: [RunRecord]) -> Run? {
        let engine = records.compactMap(\.engine)
        let external = records.compactMap(\.gps), phone = records.compactMap(\.phone)
        let track = external.isEmpty ? phone : external
        guard !engine.isEmpty || !track.isEmpty else { return nil }
        var s = meta
        let lastEngine = engine.last.map { meta.start.addingTimeInterval($0.time) }
        let ends = [lastEngine, track.last?.time].compactMap { $0 }
        s.end = max(meta.start, ends.max() ?? meta.start)
        s.engineRows = engine.count
        s.trackPoints = track.count
        s.trackSource = !external.isEmpty ? (meta.trackSource.flatMap { $0 == "iPhone" ? nil : $0 } ?? "Bluetooth GPS")
            : (phone.isEmpty ? nil : "iPhone")
        if engine.isEmpty { s.obdAdapter = nil; s.pedalSource = nil }
        else if s.obdAdapter == nil { s.obdAdapter = "OBD-II" }
        s.phoneBarometer = engine.contains { $0.phoneBaroKPa != nil } || track.contains { $0.pressure != nil }
        s.interrupted = true
        return Run(summary: s, engine: engine, track: track)
    }
}
