import Foundation

/// RPM per MPH from a tire size and the gearing, for GPS-only runs (no OBD-II), where the dyno has no RPM of its own. It is
/// the same sum as the Virtual Dyno's "Work Out RPM per MPH from Tire Size and Gearing" helper (`tireDia()` and
/// `rpmPerMph()` in virtual-dyno/index.html); if one changes, change the other. Only the RPM per MPH it gives is kept in
/// the garage: the tire size is not a garage field, so the Dragon Drive contract is unchanged.
public enum Gearing {
    /// The tire's diameter in inches from its sidewall size: metric (245/40R18, P245/40ZR18 95Y), flotation (26x10.5R15),
    /// or a diameter typed in inches ("26", "26.0 in"). Nil when it can't be read or is outside 15 to 45 in. A loaded
    /// tire rolls 1-3% smaller than its size, so RPM from it reads that much low.
    public static func tireDiameterInches(_ size: String) -> Double? {
        let s = size.trimmingCharacters(in: .whitespaces).uppercased()
        var d: Double?
        if let m = match(#"(\d{3})\s*/\s*(\d{2})\s*[A-Z]*\s*R?\s*(\d{2}(?:\.\d)?)"#, s), m.count == 3,
           let w = Double(m[0]), let a = Double(m[1]), let r = Double(m[2]) {
            d = r + 2 * w * a / 100 / 25.4
        } else if let m = match(#"^(\d{2}(?:\.\d+)?)\s*X\s*\d+(?:\.\d+)?\s*R?\s*\d{2}"#, s), let x = m.first {
            d = Double(x)
        } else if let m = match(#"^(\d{2}(?:\.\d+)?)\s*(?:IN|"|INCH(?:ES)?)?$"#, s), let x = m.first {
            d = Double(x)
        }
        guard let x = d, x >= 15, x <= 45 else { return nil }
        return x
    }

    /// Engine RPM per MPH: gear x final drive x 63,360 in a mile / (60 minutes x pi x the tire's diameter). Nil for a
    /// gear outside 0.3 to 7, a final drive outside 1.5 to 8, or a diameter outside 15 to 45 in.
    public static func rpmPerMPH(tireDiameterInches d: Double, gearRatio g: Double, finalDrive f: Double) -> Double? {
        guard d >= 15, d <= 45, g > 0.3, g < 7, f > 1.5, f < 8 else { return nil }
        return g * f * 63360 / (60 * Double.pi * d)
    }

    private static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
    }
}
