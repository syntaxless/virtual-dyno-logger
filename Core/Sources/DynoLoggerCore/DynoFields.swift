import Foundation

/// One of the Virtual Dyno's Car & Conditions fields as the page last showed it for a run: its value and where the value
/// came from. The page sends the whole list to the app after every change (its `fields` message), so the app can say
/// what was measured and what is still a default.
public struct DynoField: Codable, Equatable, Sendable, Identifiable {
    /// The page's field id: curb, load, cd, area, crr, loss, temp, da, humid, ped, wind, wdir, head, grade (shown as slope), rpmpm.
    public var id: String
    /// The page's label, such as "Curb Weight (lbs)".
    public var label: String
    public var value: Double?
    /// The page's tag: log, gps, weather, coast, car, typed, or "" for the page's default.
    public var source: String

    public init(id: String, label: String, value: Double?, source: String) {
        self.id = id
        self.label = label
        self.value = value
        self.source = source
    }

    /// The label without its unit: "Curb Weight".
    public var name: String {
        guard let i = label.firstIndex(of: "(") else { return label }
        return label[..<i].trimmingCharacters(in: .whitespaces)
    }

    /// Measured on this run: by the car's sensors, the GPS track, the weather at the time, or a coast-down.
    public var measured: Bool { ["log", "gps", "weather", "coast"].contains(source) }

    /// Where the value came from, in words: "log", "GPS", "weather", "coast-down", "garage", "typed" or "default".
    public var sourceName: String {
        switch source {
        case "log": return "log"
        case "gps": return "GPS"
        case "weather": return "weather"
        case "coast": return "coast-down"
        case "car": return "garage"
        case "tire": return "tire size"
        case "typed": return "typed"
        default: return "default"
        }
    }

    /// The value as the page shows it, without trailing zeros: "0.0118", "3,450".
    public var valueText: String {
        guard let v = value, v.isFinite else { return "–" }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = abs(v) >= 10_000
        f.groupingSeparator = ","
        f.maximumFractionDigits = 4
        f.minimumFractionDigits = 0
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    /// Reads the page's `fields` message: `{type: "fields", fields: [{id, label, value, src}], coast}`. Nil when the
    /// message is something else.
    public static func list(fromMessage m: [String: Any]) -> (fields: [DynoField], coast: String?)? {
        guard m["type"] as? String == "fields", let rows = m["fields"] as? [[String: Any]] else { return nil }
        let fields = rows.compactMap { r -> DynoField? in
            guard let id = r["id"] as? String, !id.isEmpty else { return nil }
            let value = (r["value"] as? NSNumber)?.doubleValue
            return DynoField(id: id, label: r["label"] as? String ?? id, value: value.flatMap { $0.isFinite ? $0 : nil },
                             source: r["src"] as? String ?? "")
        }
        let coast = (m["coast"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return (fields, coast)
    }
}

extension VehicleProfile {
    /// The car's own fields (the ones the garage keeps), by the dyno's field id.
    static var dynoKeys: [(id: String, path: WritableKeyPath<VehicleProfile, Double?>)] { [
        ("curb", \.curbWeightLb), ("load", \.driverCargoLb), ("cd", \.dragCoefficient), ("area", \.frontalAreaM2),
        ("crr", \.rollingResistance), ("loss", \.drivetrainLossPercent), ("ped", \.throttlePercent), ("rpmpm", \.rpmPerMPH),
        ("tank", \.tankGallons), ("tirew", \.tireWidthMm), ("tirea", \.tireAspectPercent), ("wheel", \.wheelInches),
        ("gear", \.gearRatio), ("final", \.finalDrive), ("ftype", \.fuelLbPerGallon),
    ] }

    /// This profile with the car fields the dyno measured from a coast-down, or that were typed in the dyno, put in, and
    /// which of them changed. Values from the log are left out (the log's weight, tank and drag came from this profile),
    /// except RPM per MPH, which the dyno measured from the run; so are garage values, defaults, and an RPM per MPH worked
    /// out from the tire (the tire and gearing themselves are saved). Fuel Level is the run's, not the car's. A value outside the
    /// believable range (`sanitized()`) is not saved.
    public func updated(with fields: [DynoField]) -> (profile: VehicleProfile, changed: [DynoField]) {
        var p = self
        var changed: [DynoField] = []
        for (id, path) in Self.dynoKeys {
            // RPM per MPH tagged log was measured by the dyno from this run's RPM and speed (not taken from this profile), so
            // it is kept for GPS-only runs; one worked out from the tire (tag tire) is not, the tire and gearing are.
            guard let f = fields.first(where: { $0.id == id }),
                  f.source == "coast" || f.source == "typed" || (id == "rpmpm" && f.source == "log"),
                  let v = f.value, v.isFinite else { continue }
            if id == "rpmpm" && v <= 0 { continue }
            var trial = p
            trial[keyPath: path] = v
            guard trial.sanitized()[keyPath: path] == v else { continue }
            if let old = p[keyPath: path], abs(old - v) <= abs(v) * 1e-6 { continue }
            p = trial
            changed.append(f)
        }
        return (p, changed)
    }
}
