import XCTest
@testable import DynoLoggerCore

final class GearingTests: XCTestCase {
    func testTireSizes() {
        let metric = 18 + 2 * 245 * 0.4 / 25.4
        XCTAssertEqual(Gearing.tireDiameterInches("245/40R18")!, metric, accuracy: 1e-9)
        XCTAssertEqual(Gearing.tireDiameterInches("P245/40ZR18 95Y")!, metric, accuracy: 1e-9)
        XCTAssertEqual(Gearing.tireDiameterInches("225 / 45 R 17")!, 17 + 2 * 225 * 0.45 / 25.4, accuracy: 1e-9)
        XCTAssertEqual(Gearing.tireDiameterInches("26x10.5R15")!, 26, accuracy: 1e-9)
        XCTAssertEqual(Gearing.tireDiameterInches("26.0 in")!, 26, accuracy: 1e-9)
        XCTAssertEqual(Gearing.tireDiameterInches("27")!, 27, accuracy: 1e-9)
        XCTAssertNil(Gearing.tireDiameterInches("junk"))
        XCTAssertNil(Gearing.tireDiameterInches("10"))
    }

    /// The same numbers as the dyno's gearing_helper check (tools/functional.py), so the app and the page agree.
    func testRPMPerMPHMatchesTheDyno() {
        let d = Gearing.tireDiameterInches("245/40R18")!
        let r = Gearing.rpmPerMPH(tireDiameterInches: d, gearRatio: 1.0, finalDrive: 3.683)!
        XCTAssertEqual(r, 1.0 * 3.683 * 63360 / (60 * Double.pi * d), accuracy: 1e-9)
        XCTAssertEqual((r * 10).rounded() / 10, 48.1)
        XCTAssertNil(Gearing.rpmPerMPH(tireDiameterInches: d, gearRatio: 0, finalDrive: 3.683))
        XCTAssertNil(Gearing.rpmPerMPH(tireDiameterInches: d, gearRatio: 1.0, finalDrive: 12))
        XCTAssertNil(Gearing.rpmPerMPH(tireDiameterInches: 10, gearRatio: 1.0, finalDrive: 3.683))
    }
}
