import Foundation

/// What the person types once per vehicle in the app, so the dyno does not have to be told again: weight, and drag if
/// they know it. A coast-down measures drag only relative to mass, so the weight here is what makes a fitted drag
/// number mean anything. Every field is optional; an empty one is simply not written.
public struct VehicleProfile: Codable, Equatable, Sendable {
    /// Curb weight with a full tank, lb. That is what US specifications give (SAE J1100).
    public var curbWeightLb: Double?
    /// Driver, passengers and cargo, lb.
    public var driverCargoLb: Double?
    /// Fuel tank size, US gallons. With the car's fuel level, it takes off the fuel that is not in the tank.
    public var tankGallons: Double?
    public var dragCoefficient: Double?
    public var frontalAreaM2: Double?
    /// The rest of the Virtual Dyno's per-car fields (Car & Conditions), sent to the app's Dyno tab with each run. The
    /// dyno fills a field from these only when nothing measured it.
    public var rollingResistance: Double?
    /// Drivetrain loss, %.
    public var drivetrainLossPercent: Double?
    /// The dyno's "Throttle Position >= (%)": how far down the pedal must be for a pull to count.
    public var throttlePercent: Double?
    /// RPM per MPH in the gear you pull in, for GPS-only runs (no OBD-II), so the dyno can show RPM and torque.
    public var rpmPerMPH: Double?
    /// Tire size as on the sidewall (245/40R18: 245 mm, 40 %, 18 in) and the gearing of the pull gear. The dyno works out RPM
    /// per MPH from them only for a run with no RPM, and only when no measured or typed RPM per MPH is there.
    public var tireWidthMm: Double?
    public var tireAspectPercent: Double?
    public var wheelInches: Double?
    public var gearRatio: Double?
    public var finalDrive: Double?
    /// The fuel type as its weight, lb per US gallon (`fuelTypes`): the dyno uses it for the fuel missing from the tank.
    public var fuelLbPerGallon: Double?

    /// Gasoline, about 0.73 kg per litre.
    public static let gasolineLbPerGallon = 6.1
    /// The fuel types the apps offer, by weight (Dragon Drive contract `fuelLbPerGal`): gasoline, ethanol blends linear in the
    /// ethanol share between gasoline (E10) and ethanol, and diesel.
    public static let fuelTypes: [(name: String, lbPerGallon: Double)] = [
        ("Gasoline", 6.1), ("E30", 6.21), ("E50", 6.33), ("E60", 6.38), ("E85", 6.52), ("Diesel", 7.1),
    ]

    public init(curbWeightLb: Double? = nil, driverCargoLb: Double? = nil, tankGallons: Double? = nil,
                dragCoefficient: Double? = nil, frontalAreaM2: Double? = nil, rollingResistance: Double? = nil,
                drivetrainLossPercent: Double? = nil, throttlePercent: Double? = nil, rpmPerMPH: Double? = nil,
                tireWidthMm: Double? = nil, tireAspectPercent: Double? = nil, wheelInches: Double? = nil,
                gearRatio: Double? = nil, finalDrive: Double? = nil, fuelLbPerGallon: Double? = nil) {
        self.curbWeightLb = curbWeightLb
        self.driverCargoLb = driverCargoLb
        self.tankGallons = tankGallons
        self.dragCoefficient = dragCoefficient
        self.frontalAreaM2 = frontalAreaM2
        self.rollingResistance = rollingResistance
        self.drivetrainLossPercent = drivetrainLossPercent
        self.throttlePercent = throttlePercent
        self.rpmPerMPH = rpmPerMPH
        self.tireWidthMm = tireWidthMm
        self.tireAspectPercent = tireAspectPercent
        self.wheelInches = wheelInches
        self.gearRatio = gearRatio
        self.finalDrive = finalDrive
        self.fuelLbPerGallon = fuelLbPerGallon
    }

    public var isEmpty: Bool {
        curbWeightLb == nil && driverCargoLb == nil && tankGallons == nil && dragCoefficient == nil && frontalAreaM2 == nil
            && rollingResistance == nil && drivetrainLossPercent == nil && throttlePercent == nil && rpmPerMPH == nil
            && tireWidthMm == nil && tireAspectPercent == nil && wheelInches == nil && gearRatio == nil && finalDrive == nil && fuelLbPerGallon == nil
    }

    /// The car's weight at a fuel level (%): the full-tank curb weight less the missing fuel. With no fuel level or no
    /// tank size, the curb weight as typed.
    public func weightLb(fuelPercent: Double?) -> Double? {
        guard let curb = curbWeightLb else { return nil }
        guard let f = fuelPercent, let tank = tankGallons, f.isFinite, tank > 0 else { return curb }
        return curb - (1 - min(100, max(0, f)) / 100) * tank * (fuelLbPerGallon ?? Self.gasolineLbPerGallon)
    }

    /// Keeps only believable values, so a typo does not reach the dyno (the dyno checks its own ranges too).
    public func sanitized() -> VehicleProfile {
        func r(_ x: Double?, _ lo: Double, _ hi: Double) -> Double? { x.flatMap { $0.isFinite && $0 >= lo && $0 <= hi ? $0 : nil } }
        return VehicleProfile(curbWeightLb: r(curbWeightLb, 500, 15000), driverCargoLb: r(driverCargoLb, 0, 3000),
                              tankGallons: r(tankGallons, 1, 60), dragCoefficient: r(dragCoefficient, 0.1, 1.5),
                              frontalAreaM2: r(frontalAreaM2, 0.5, 8), rollingResistance: r(rollingResistance, 0.004, 0.03),
                              drivetrainLossPercent: r(drivetrainLossPercent, 0, 40), throttlePercent: r(throttlePercent, 30, 100),
                              rpmPerMPH: r(rpmPerMPH, 10, 250), tireWidthMm: r(tireWidthMm, 100, 450),
                              tireAspectPercent: r(tireAspectPercent, 20, 100), wheelInches: r(wheelInches, 10, 30),
                              gearRatio: r(gearRatio, 0.3, 7), finalDrive: r(finalDrive, 1.5, 8),
                              fuelLbPerGallon: r(fuelLbPerGallon, 5, 8))
    }

    /// The Virtual Dyno's field ids and values for this car (its Car & Conditions fields), for the app's Dyno tab.
    public var dynoFields: [String: Double] {
        var f: [String: Double] = [:]
        f["curb"] = curbWeightLb
        f["load"] = driverCargoLb
        f["cd"] = dragCoefficient
        f["area"] = frontalAreaM2
        f["crr"] = rollingResistance
        f["loss"] = drivetrainLossPercent
        f["ped"] = throttlePercent
        f["rpmpm"] = rpmPerMPH
        f["tank"] = tankGallons
        f["tirew"] = tireWidthMm
        f["tirea"] = tireAspectPercent
        f["wheel"] = wheelInches
        f["gear"] = gearRatio
        f["final"] = finalDrive
        f["ftype"] = fuelLbPerGallon
        return f
    }
}
