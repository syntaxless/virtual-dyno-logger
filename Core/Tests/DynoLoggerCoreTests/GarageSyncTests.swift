import XCTest
@testable import DynoLoggerCore

final class GarageSyncTests: XCTestCase {
    private func car(_ name: String, curb: Double? = nil, cd: Double? = nil, tank: Double? = nil, photo: Double? = nil,
                     key: String? = nil) -> GarageCar {
        GarageCar(name: name, profile: VehicleProfile(curbWeightLb: curb, tankGallons: tank, dragCoefficient: cd), photoAt: photo,
                  key: key)
    }

    func testRenameElsewhereIsTheSameCar() {
        // Renamed in Dragon Drive while the phone changed its weight: one car, with the new name and the phone's edit.
        let base = [car("Golf R", curb: 3400, cd: 0.30, key: "k1"), car("Miata", key: "k2")]
        let out = merge(base, [car("Golf R", curb: 3450, cd: 0.30, key: "k1"), car("Miata", key: "k2")],
                        [car("Golf R Mk7", curb: 3400, cd: 0.33, key: "k1"), car("Miata", key: "k2")])
        XCTAssertEqual(out.map(\.name), ["Golf R Mk7", "Miata"])
        XCTAssertEqual(out[0].key, "k1")
        XCTAssertEqual(out[0].profile.curbWeightLb, 3450)
        XCTAssertEqual(out[0].profile.dragCoefficient, 0.33)
    }

    func testRenameOntoAnotherCarsOldName() {
        // Dragon Drive renamed A to B and B to C: matched by key, not by name.
        let base = [car("A", curb: 1, key: "a"), car("B", curb: 2, key: "b")]
        let out = merge(base, base, [car("B", curb: 1, key: "a"), car("C", curb: 2, key: "b")])
        XCTAssertEqual(out.map(\.name), ["B", "C"])
        XCTAssertEqual(out.map(\.key), ["a", "b"])
        XCTAssertEqual(out.map(\.profile.curbWeightLb), [1, 2])
    }

    func testCarsWithNoKeyMatchByName() {
        // A car made on the phone before it was ever synced gets Dragon Drive's key.
        let out = merge(nil, [car("golf r", curb: 3400)], [car("Golf R", cd: 0.32, key: "k1")])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].key, "k1")
        XCTAssertEqual(out[0].profile.curbWeightLb, 3400)
        // Same name but a different key is a different car (deleted and made again in Dragon Drive): Dragon Drive's wins.
        let again = merge([car("A", curb: 1, key: "old")], [car("A", curb: 1, key: "old")], [car("A", curb: 5, key: "new")])
        XCTAssertEqual(again.map(\.key), ["new"])
        XCTAssertEqual(again[0].profile.curbWeightLb, 5)
    }

    func testAKeyOnlyChangeIsWrittenBack() {
        XCTAssertFalse(GarageSync.sameGarage([car("A", key: "k")], [car("A")]))
        XCTAssertTrue(GarageSync.sameGarage([car("A", key: "k")], [car("A", key: "k")]))
    }

    private func merge(_ base: [GarageCar]?, _ local: [GarageCar], _ remote: [GarageCar], localNewer: Bool = true) -> [GarageCar] {
        GarageSync.merge(base: base, local: local, remote: remote, localEditedAt: localNewer ? 2 : 1, remoteEditedAt: localNewer ? 1 : 2)
    }

    func testUnitsRoundTrip() {
        let p = VehicleProfile(curbWeightLb: 3450.2, driverCargoLb: 200, tankGallons: 14.5, dragCoefficient: 0.32,
                               frontalAreaM2: 2.2, rollingResistance: 0.012, drivetrainLossPercent: 18,
                               throttlePercent: 90, rpmPerMPH: 67)
        let d = GarageSync.dragonDrive(p)
        XCTAssertEqual(d["curbKg"]!, 1565.0, accuracy: 0.1)
        XCTAssertEqual(d["tankL"]!, 54.89, accuracy: 0.01)
        XCTAssertEqual(d["pedPct"], 90)
        XCTAssertEqual(d["rpmPerMph"], 67)
        XCTAssertEqual(GarageSync.profile(d), p)
        XCTAssertTrue(GarageSync.dragonDrive(VehicleProfile()).isEmpty)
    }

    func testFirstSyncAddsTheGaragesTogether() {
        let out = merge(nil, [car("Golf R", curb: 3400), car("Miata")], [car("golf r", cd: 0.32), car("Civic")])
        XCTAssertEqual(out.map(\.name), ["golf r", "Civic", "Miata"])   // Dragon Drive's name and order, then new cars
        XCTAssertEqual(out[0].profile.curbWeightLb, 3400)
        XCTAssertEqual(out[0].profile.dragCoefficient, 0.32)
    }

    func testFirstSyncConflictGoesToTheNewerSide() {
        XCTAssertEqual(merge(nil, [car("A", curb: 3400)], [car("A", curb: 3500)], localNewer: true)[0].profile.curbWeightLb, 3400)
        XCTAssertEqual(merge(nil, [car("A", curb: 3400)], [car("A", curb: 3500)], localNewer: false)[0].profile.curbWeightLb, 3500)
    }

    func testChangeOnOneSideWinsOverNoChange() {
        let base = [car("A", curb: 3400, cd: 0.30)]
        // The phone changed curb; Dragon Drive changed Cd. Both stay, whichever side is newer.
        for newer in [true, false] {
            let out = merge(base, [car("A", curb: 3450, cd: 0.30)], [car("A", curb: 3400, cd: 0.33)], localNewer: newer)
            XCTAssertEqual(out[0].profile.curbWeightLb, 3450)
            XCTAssertEqual(out[0].profile.dragCoefficient, 0.33)
        }
        // A field cleared on one side is cleared.
        XCTAssertNil(merge(base, [car("A", curb: 3400)], base, localNewer: false)[0].profile.dragCoefficient)
    }

    func testDeletes() {
        let base = [car("A", curb: 3400), car("B")]
        // Deleted on the phone, unchanged in Dragon Drive: gone.
        XCTAssertEqual(merge(base, [car("B")], base).map(\.name), ["B"])
        // Deleted in Dragon Drive, unchanged on the phone: gone.
        XCTAssertEqual(merge(base, base, [car("A", curb: 3400)]).map(\.name), ["A"])
        // Deleted on the phone but edited in Dragon Drive since: the edit wins and it comes back.
        XCTAssertEqual(merge(base, [car("B")], [car("A", curb: 3500), car("B")]).map(\.name), ["A", "B"])
        // Deleted in Dragon Drive but edited on the phone since: kept.
        XCTAssertEqual(merge(base, [car("A", curb: 3500), car("B")], [car("B")]).map(\.name), ["B", "A"])
    }

    func testPhotoTimes() {
        let base = [car("A", photo: 100)]
        XCTAssertEqual(merge(base, [car("A", photo: 200)], base)[0].photoAt, 200)   // new photo on the phone
        XCTAssertEqual(merge(base, base, [car("A", photo: 300)])[0].photoAt, 300)   // new photo in Dragon Drive
        XCTAssertNil(merge(base, [car("A")], base)[0].photoAt)                     // removed on the phone
    }

    func testDragonDrivePlaceholderIsLeftAlone() {
        XCTAssertEqual(merge(nil, [car("Golf R")], [car("My vehicle")]).map(\.name), ["Golf R"])
        XCTAssertEqual(merge(nil, [car("Golf R")], [car("My vehicle", curb: 3000)]).map(\.name), ["My vehicle", "Golf R"])
    }

    func testNothingChangedIsStable() {
        let g = [car("A", curb: 3400, tank: 14.5, photo: 5), car("B", cd: 0.3)]
        XCTAssertEqual(merge(g, g, g), g)
        XCTAssertEqual(merge(nil, g, g), g)
    }

    func testDragonDriveNamesKeepItsPlaceholder() {
        let merged = [car("Golf R")]
        XCTAssertEqual(GarageSync.dragonDriveNames(merged: merged, remote: ["My vehicle"]), ["My vehicle", "Golf R"])
        XCTAssertEqual(GarageSync.dragonDriveNames(merged: merged, remote: ["Civic"]), ["Golf R"])
        XCTAssertEqual(GarageSync.dragonDriveNames(merged: [], remote: []), ["My vehicle"])
    }

    func testSameGarage() {
        XCTAssertTrue(GarageSync.sameGarage([car("A", curb: 3400)], [car("A", curb: 3400.0000001)]))
        XCTAssertFalse(GarageSync.sameGarage([car("A", curb: 3400)], [car("A", curb: 3401)]))
        XCTAssertFalse(GarageSync.sameGarage([car("A"), car("B")], [car("B"), car("A")]))
    }
}
