import Foundation
import XCTest
@testable import DynoLoggerCore

/// The garage sample in Dragon Drive's ecosystem contract (syntaxless/dragon-drive contract/garage.sample.json) must
/// come through GarageSync's unit conversion unchanged, key for key. CI checks out dragon-drive and sets CONTRACT_DIR;
/// without it (a local run) the test is skipped. tools/check_contract.py checks the field names and constants.
final class ContractTests: XCTestCase {
    func testGarageSampleRoundTrips() throws {
        guard let dir = ProcessInfo.processInfo.environment["CONTRACT_DIR"], !dir.isEmpty else {
            throw XCTSkip("CONTRACT_DIR is not set (CI points it at dragon-drive/contract)")
        }
        let file = URL(fileURLWithPath: dir).appendingPathComponent("garage.sample.json")
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw XCTSkip("Dragon Drive has no contract/garage.sample.json yet")
        }
        let data = try Data(contentsOf: file)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let garage = try XCTUnwrap(json["garage"] as? [String: Any])
        XCTAssertFalse(garage.isEmpty)
        for (name, value) in garage {
            let car = try XCTUnwrap(value as? [String: Any], name)
            var dyno: [String: Double] = [:]
            for (k, v) in car["dyno"] as? [String: Any] ?? [:] {
                dyno[k] = try XCTUnwrap((v as? NSNumber)?.doubleValue, "\(name).\(k) is not a number")
                XCTAssertTrue(GarageSync.dragonDriveKeys.contains(k), "\(name).\(k) is not a field the logger syncs")
            }
            let back = GarageSync.dragonDrive(GarageSync.profile(dyno))
            XCTAssertEqual(Set(back.keys), Set(dyno.keys), name)
            for (k, x) in dyno {
                // The logger rounds weights to 0.1 lb and the tank to 0.01 gal on the way in.
                XCTAssertEqual(back[k] ?? .nan, x, accuracy: 0.05, "\(name).\(k)")
            }
        }
    }
}
