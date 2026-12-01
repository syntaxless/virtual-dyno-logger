import Foundation

/// The cars in the garage, by name, in the order they were added. The current car is the "vehicle" setting the
/// recorder already reads, and each car's weight and drag stay in VehicleProfiles under its name, as in 1.1, so a
/// profile typed in 1.1 carries over. The list is one name per line in UserDefaults ("garage"), so views can bind it
/// with @AppStorage.
enum Garage {
    static let key = "garage"

    /// The cars in `raw`, with the current car added at the top when it isn't there yet (a name from 1.1, or the
    /// screenshot mode's).
    static func cars(_ raw: String, current: String) -> [String] {
        var cars: [String] = []
        for name in raw.split(separator: "\n").map(clean) where !name.isEmpty && !cars.contains(where: { same($0, name) }) {
            cars.append(name)
        }
        let c = clean(current)
        if !c.isEmpty, !cars.contains(where: { same($0, c) }) { cars.insert(c, at: 0) }
        return cars
    }

    static func join(_ cars: [String]) -> String { cars.joined(separator: "\n") }

    /// Two names are the same car when they share a profile: case, spaces and punctuation don't count.
    static func same(_ a: String, _ b: String) -> Bool { VehicleProfiles.id(a) == VehicleProfiles.id(b) }

    static func clean<S: StringProtocol>(_ name: S) -> String {
        name.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// One line for a car's profile, such as "3,550 lb, Cd 0.32", or nil when nothing is typed.
    static func summary(for car: String) -> String? {
        guard let p = VehicleProfiles.profile(for: car) else { return nil }
        var parts: [String] = []
        if let w = p.curbWeightLb { parts.append((w + (p.driverCargoLb ?? 0)).formatted(.number.precision(.fractionLength(0))) + " lb") }
        if let c = p.dragCoefficient { parts.append(String(format: "Cd %.2f", c)) }
        if let a = p.frontalAreaM2 { parts.append(String(format: "%.2f m²", a)) }
        if let t = p.tireSize { parts.append(t) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
