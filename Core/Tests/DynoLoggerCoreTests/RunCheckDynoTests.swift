import Foundation
import XCTest
@testable import DynoLoggerCore

/// RunCheck is a port of the Virtual Dyno's coast search, so it must find exactly the coasts the dyno finds, and every
/// pull it calls good must be one the dyno finds. tools/data/runcheck.sample.json holds one run and the dyno's answer
/// for it; tools/check_runcheck.py (CI) checks the dyno still gives that answer. When the dyno changes, that script's
/// --update records the new answer and this test then fails until RunCheck.swift matches it.
final class RunCheckDynoTests: XCTestCase {
    private struct Sample: Decodable {
        struct Coast: Decodable { let a: Int; let b: Int; let gear: Bool }
        let t: [Double]
        let kmh: [Double]
        let rpm: [Double]
        let ped: [Double]
        let kap: Double
        let coasts: [Coast]
        let pulls: [[Double]]
    }

    private func sample() throws -> Sample {
        let url = URL(fileURLWithPath: #filePath)          // Core/Tests/DynoLoggerCoreTests/this file
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tools/data/runcheck.sample.json")
        return try JSONDecoder().decode(Sample.self, from: Data(contentsOf: url))
    }

    private func engine(_ s: Sample) -> [EngineSample] {
        s.t.indices.map { EngineSample(time: s.t[$0], rpm: s.rpm[$0], speedKmh: s.kmh[$0], pedalRaw: s.ped[$0]) }
    }

    func testCoastsMatchTheDyno() throws {
        let s = try sample()
        let got = RunCheck.coasts(engine(s), scale: PedalScale(low: 0, high: 100), kap: s.kap)
        let want = s.coasts
        XCTAssertEqual(got.count, want.count, "RunCheck finds \(got.count) coasts, the dyno \(want.count)")
        for (g, w) in zip(got, want) {
            XCTAssertEqual(g.start, s.t[w.a], "coast start")
            XCTAssertEqual(g.end, s.t[w.b], "coast end")
            XCTAssertEqual(g.status == .inGear, w.gear, "in gear")
        }
    }

    func testGoodPullsAreDynoPulls() throws {
        let s = try sample()
        let pulls = RunCheck.pulls(engine(s), scale: PedalScale(low: 0, high: 100))
        let dyno = s.pulls.map { ($0[0], $0[1]) }
        XCTAssertFalse(dyno.isEmpty)
        let good = pulls.filter(\.good)
        XCTAssertFalse(good.isEmpty)
        for p in good {
            // the dyno's pull covers most of it (the dyno trims the first and last moments of a pull)
            let covered = dyno.map { max(0, min($0.1, p.end) - max($0.0, p.start)) }.max() ?? 0
            XCTAssertGreaterThan(covered, 0.8 * p.duration, "RunCheck calls \(p.start)-\(p.end) s a good pull; the dyno finds \(dyno)")
        }
        for d in dyno {
            XCTAssertTrue(pulls.contains { $0.start < d.1 && $0.end > d.0 }, "the dyno finds a pull at \(d) that RunCheck does not")
        }
        // a pull with a shift in it is never good: the dyno splits it in two
        XCTAssertTrue(pulls.contains { !$0.oneGear && !$0.good })
    }
}
