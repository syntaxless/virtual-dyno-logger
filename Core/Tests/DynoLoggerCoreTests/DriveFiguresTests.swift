import DynoLoggerCore
import Foundation
import XCTest

final class DriveFiguresTests: XCTestCase {
    func testGPXPointsReadBack() {
        let t = Date(timeIntervalSince1970: 1_764_700_000.125)
        let pts = [TrackPoint(time: t, latitude: 40.1234567, longitude: -105.7654321, altitude: 1600.25, speed: 12.5, course: 90),
                   TrackPoint(time: t.addingTimeInterval(0.04), latitude: 40.1235, longitude: -105.7654, speed: nil)]
        let back = GPX.points(GPX.document(pts, name: "x"))
        XCTAssertEqual(back.count, 2)
        XCTAssertEqual(back[0].latitude, 40.1234567, accuracy: 1e-9)
        XCTAssertEqual(back[0].longitude, -105.7654321, accuracy: 1e-9)
        XCTAssertEqual(back[0].altitude ?? 0, 1600.25, accuracy: 1e-9)
        XCTAssertEqual(back[0].speed ?? 0, 12.5, accuracy: 1e-9)
        XCTAssertEqual(back[0].time.timeIntervalSince1970, t.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertNil(back[1].speed)
        XCTAssertNil(back[1].altitude)
        // Another app's GPX 1.1: single-quoted attributes are not ours, but the usual double quotes and no milliseconds are.
        let other = GPX.points(#"<trkpt lat="1.5" lon="2.5"><time>2026-12-02T08:00:00Z</time></trkpt>"#)
        XCTAssertEqual(other.first?.latitude, 1.5)
    }

    func testFiguresTextAndOldSummaries() throws {
        let f = SessionSummary.DriveFigures(distance: 3877, moving: 53, topSpeed: 60, zeroTo60: 4.32, sixtyTo130: 6.13,
                                            eighth: 8.1, quarter: 11.73, quarterTrap: 63.73)
        XCTAssertEqual(f.distanceText, "2.4 mi")
        XCTAssertEqual(f.runsText, "0-60 4.3 s · 1/4 mi 11.7 s @ 143 MPH · 60-130 6.1 s")
        XCTAssertEqual(SessionSummary.DriveFigures(distance: 100, moving: 5, topSpeed: 3).runsText, "")
        var s = SessionSummary(vehicle: "Golf R", start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 60),
                               engineRows: 0, trackPoints: 2, trackSource: "iPhone", obdAdapter: nil, pedalSource: nil, goProRecorded: false)
        let enc = JSONEncoder(), dec = JSONDecoder()
        XCTAssertNil(try dec.decode(SessionSummary.self, from: enc.encode(s)).drive)
        s.drive = f
        s.dragonDrive = "sent"
        let back = try dec.decode(SessionSummary.self, from: enc.encode(s))
        XCTAssertEqual(back.drive, f)
        XCTAssertEqual(back.dragonDrive, "sent")
    }
}
