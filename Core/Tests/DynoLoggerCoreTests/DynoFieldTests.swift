import XCTest
@testable import DynoLoggerCore

final class DynoFieldTests: XCTestCase {
    func testReadsThePagesFieldsMessage() {
        let m: [String: Any] = [
            "type": "fields",
            "fields": [
                ["id": "curb", "label": "Curb Weight (lbs)", "value": NSNumber(value: 3450), "src": "log"],
                ["id": "crr", "label": "Rolling Resistance", "value": NSNumber(value: 0.0118), "src": "coast"],
                ["id": "wind", "label": "Wind Speed (MPH)", "value": NSNull(), "src": ""],
            ] as [[String: Any]],
            "coast": "Two coasts give drag 0.31.",
        ]
        guard let r = DynoField.list(fromMessage: m) else { return XCTFail("not read") }
        XCTAssertEqual(r.fields.map(\.id), ["curb", "crr", "wind"])
        XCTAssertEqual(r.fields[0].name, "Curb Weight")
        XCTAssertEqual(r.fields[0].valueText, "3450")
        XCTAssertEqual(r.fields[1].valueText, "0.0118")
        XCTAssertEqual(r.fields[1].sourceName, "coast-down")
        XCTAssertTrue(r.fields[1].measured)
        XCTAssertNil(r.fields[2].value)
        XCTAssertEqual(r.fields[2].sourceName, "default")
        XCTAssertFalse(r.fields[2].measured)
        XCTAssertEqual(r.coast, "Two coasts give drag 0.31.")
        XCTAssertNil(DynoField.list(fromMessage: ["type": "peaks", "pulls": 0]))
    }

    func testOnlyCoastAndTypedCarFieldsGoBackToTheCar() {
        let p = VehicleProfile(curbWeightLb: 3400, tankGallons: 14.5, dragCoefficient: 0.32, rollingResistance: 0.012)
        let fields = [
            DynoField(id: "curb", label: "Curb Weight (lbs)", value: 3350, source: "log"),     // from this profile
            DynoField(id: "cd", label: "Drag Coefficient", value: 0.305, source: "coast"),
            DynoField(id: "crr", label: "Rolling Resistance", value: 0.0118, source: "coast"),
            DynoField(id: "loss", label: "Drivetrain Loss (%)", value: 17, source: "typed"),
            DynoField(id: "area", label: "Frontal Area (m²)", value: 2.2, source: ""),          // a default
            DynoField(id: "load", label: "Driver + Cargo (lbs)", value: 250, source: "car"),     // already the garage's
            DynoField(id: "temp", label: "Air Temp (°F)", value: 70, source: "typed"),          // not a car field
            DynoField(id: "rpmpm", label: "RPM per MPH (GPS Only)", value: 0, source: "typed"),  // 0 means unknown
            DynoField(id: "tank", label: "Fuel Tank (gal)", value: 15, source: "log"),          // the log's column, from this profile
            DynoField(id: "fuel", label: "Fuel Level (%)", value: 40, source: "typed"),         // the run's, not the car's
            DynoField(id: "tirew", label: "Tire Width (mm)", value: 245, source: "typed"),
        ]
        let r = p.updated(with: fields)
        XCTAssertEqual(r.changed.map(\.id), ["cd", "crr", "loss", "tirew"])
        XCTAssertEqual(r.profile.tireWidthMm, 245)
        XCTAssertEqual(r.profile.curbWeightLb, 3400)
        XCTAssertEqual(r.profile.tankGallons, 14.5)
        XCTAssertEqual(r.profile.dragCoefficient, 0.305)
        XCTAssertEqual(r.profile.rollingResistance, 0.0118)
        XCTAssertEqual(r.profile.drivetrainLossPercent, 17)
        XCTAssertNil(r.profile.frontalAreaM2)
        XCTAssertNil(r.profile.driverCargoLb)
        XCTAssertNil(r.profile.rpmPerMPH)
    }

    func testMeasuredRPMPerMPHGoesBackButOneFromTheTireDoesNot() {
        let measured = VehicleProfile().updated(with: [DynoField(id: "rpmpm", label: "RPM per MPH (GPS Only)", value: 58.6, source: "log")])
        XCTAssertEqual(measured.profile.rpmPerMPH, 58.6)
        let worked = VehicleProfile().updated(with: [DynoField(id: "rpmpm", label: "RPM per MPH (GPS Only)", value: 61.2, source: "tire")])
        XCTAssertTrue(worked.changed.isEmpty)
        XCTAssertEqual(DynoField(id: "rpmpm", label: "", value: 61.2, source: "tire").sourceName, "tire size")
    }

    func testNothingChangesWhenTheCarAlreadyHasTheValueOrItIsUnbelievable() {
        let p = VehicleProfile(rollingResistance: 0.0118)
        let r = p.updated(with: [
            DynoField(id: "crr", label: "Rolling Resistance", value: 0.0118, source: "coast"),
            DynoField(id: "cd", label: "Drag Coefficient", value: 3, source: "typed"),
        ])
        XCTAssertTrue(r.changed.isEmpty)
        XCTAssertEqual(r.profile, p)
    }

    func testSummaryKeepsTheFieldsAndReadsOlderFiles() throws {
        var s = SessionSummary(vehicle: "Golf R", start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 60),
                               engineRows: 1, trackPoints: 1, trackSource: nil, obdAdapter: nil, pedalSource: nil, goProRecorded: false)
        s.dynoFields = [DynoField(id: "crr", label: "Rolling Resistance", value: 0.0118, source: "coast")]
        s.dynoCoast = "A coast gives 0.0118."
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(SessionSummary.self, from: try enc.encode(s))
        XCTAssertEqual(back, s)
        var old = try JSONSerialization.jsonObject(with: try enc.encode(s)) as! [String: Any]
        old.removeValue(forKey: "dynoFields")
        old.removeValue(forKey: "dynoCoast")
        let older = try dec.decode(SessionSummary.self, from: try JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(older.dynoFields)
        XCTAssertNil(older.dynoCoast)
    }
}
