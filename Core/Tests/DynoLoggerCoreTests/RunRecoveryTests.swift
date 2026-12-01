import XCTest
@testable import DynoLoggerCore

final class RunRecoveryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func meta(trackSource: String? = nil, obd: String? = "OBDLink CX") -> SessionSummary {
        SessionSummary(vehicle: "Golf R", start: start, end: start, engineRows: 0, trackPoints: 0, trackSource: trackSource,
                       obdAdapter: obd, pedalSource: .pedal, goProRecorded: false)
    }

    private func fix(_ s: Double) -> TrackPoint {
        TrackPoint(time: start.addingTimeInterval(s), latitude: 51, longitude: -1, altitude: 100, speed: 20, course: 90)
    }

    /// The journal writes and reads with a plain JSONEncoder and JSONDecoder: each line and the meta must round-trip.
    func testJournalLinesRoundTrip() throws {
        let lines = [RunRecord(engine: EngineSample(time: 1.5, rpm: 3000, speedKmh: 80, pedalRaw: 90, phoneBaroKPa: 98.1)),
                     RunRecord(gps: fix(1.6)), RunRecord(phone: fix(2))]
        let enc = JSONEncoder(), dec = JSONDecoder()
        for r in lines {
            let d = try enc.encode(r)
            XCTAssertFalse(d.contains(0x0A), "a journal line must be one line")
            XCTAssertEqual(try dec.decode(RunRecord.self, from: d), r)
        }
        var m = meta(); m.weather = []
        XCTAssertEqual(try dec.decode(SessionSummary.self, from: enc.encode(m)), m)
    }

    func testNothingRecorded() {
        XCTAssertNil(RunRecovery.run(meta: meta(), records: []))
    }

    func testEngineAndPhoneTrack() throws {
        let recs = (0..<20).map { RunRecord(engine: EngineSample(time: Double($0) * 0.1, rpm: 3000, speedKmh: 80)) }
            + (0..<3).map { RunRecord(phone: fix(Double($0))) }
        let r = try XCTUnwrap(RunRecovery.run(meta: meta(), records: recs))
        XCTAssertEqual(r.engine.count, 20)
        XCTAssertEqual(r.track.count, 3)
        XCTAssertEqual(r.summary.trackSource, "iPhone")
        XCTAssertEqual(r.summary.obdAdapter, "OBDLink CX")
        XCTAssertEqual(r.summary.end, start.addingTimeInterval(2))
        XCTAssertEqual(r.summary.interrupted, true)
    }

    func testBluetoothGPSWinsOverPhone() throws {
        let recs = [RunRecord(phone: fix(0)), RunRecord(gps: fix(0.04)), RunRecord(gps: fix(5)), RunRecord(phone: fix(1))]
        let r = try XCTUnwrap(RunRecovery.run(meta: meta(trackSource: "RaceBox Mini S", obd: nil), records: recs))
        XCTAssertEqual(r.track.map(\.time), [fix(0.04).time, fix(5).time])
        XCTAssertEqual(r.summary.trackSource, "RaceBox Mini S")
        XCTAssertNil(r.summary.obdAdapter)
        XCTAssertNil(r.summary.pedalSource)
        XCTAssertEqual(r.summary.end, start.addingTimeInterval(5))
    }

    func testRecoveredRunWritesASession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rec-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let recs = [RunRecord(engine: EngineSample(time: 0, rpm: 2500, speedKmh: 60)), RunRecord(phone: fix(0.5))]
        let r = try XCTUnwrap(RunRecovery.run(meta: meta(), records: recs))
        let dir = try SessionFiles.write(to: root, summary: r.summary, engine: r.engine, track: r.track)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(files.contains { $0.hasSuffix(".csv") })
        XCTAssertTrue(files.contains { $0.hasSuffix(".gpx") })
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(SessionSummary.self, from: Data(contentsOf: dir.appendingPathComponent("session.json")))
        XCTAssertEqual(back.interrupted, true)
    }
}
