import Foundation

/// One car as garage sync sees it: its name, its per-car dyno fields and when its photo was last set (milliseconds
/// since 1970, the way Dragon Drive stores `photoAt`; nil for no photo).
public struct GarageCar: Codable, Equatable, Sendable {
    public var name: String
    public var profile: VehicleProfile
    public var photoAt: Double?

    public init(name: String, profile: VehicleProfile = VehicleProfile(), photoAt: Double? = nil) {
        self.name = name
        self.profile = profile
        self.photoAt = photoAt
    }
}

/// Two-way sync of the garage with a Dragon Drive account (dragondrive.turboloser.co).
///
/// Dragon Drive keeps its garage in the account's settings: `vehicles` (the names, in order) and `garage[name]`, where
/// `dyno` holds the car's dyno fields in fixed metric units (`curbKg`, `loadKg`, `cd`, `areaM2`, `crr`, `lossPct`, and,
/// for the fields only the logger had before, `tankL`, `pedPct`, `rpmPerMph`) and `photoAt` says when the cover photo
/// was set. Everything else in a Dragon Drive car (its description, extra photos, privacy) is left as it is.
///
/// `merge` is a three-way merge against the garage as it was after the last sync (`base`): a change on one side wins
/// over no change on the other, and when both sides changed the same field, the side edited last wins. A car deleted on
/// one side goes, unless the other side changed it since. With no base (the first sync on this account), the two
/// garages are added together and a field set on only one side is kept.
public enum GarageSync {
    static let lbPerKg = 1 / 0.45359237
    static let litresPerGallon = 3.785411784

    /// Dragon Drive's first, unnamed car. It is not brought into the logger unless something is set on it.
    public static let placeholder = "My vehicle"

    /// Same car: names compared without case, spaces or punctuation, as the logger's profiles are.
    public static func key(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }

    // MARK: Dragon Drive's units

    /// The `dyno` object Dragon Drive stores for a profile.
    public static func dragonDrive(_ p: VehicleProfile) -> [String: Double] {
        var d: [String: Double] = [:]
        d["curbKg"] = p.curbWeightLb.map { $0 / lbPerKg }
        d["loadKg"] = p.driverCargoLb.map { $0 / lbPerKg }
        d["tankL"] = p.tankGallons.map { $0 * litresPerGallon }
        d["cd"] = p.dragCoefficient
        d["areaM2"] = p.frontalAreaM2
        d["crr"] = p.rollingResistance
        d["lossPct"] = p.drivetrainLossPercent
        d["pedPct"] = p.throttlePercent
        d["rpmPerMph"] = p.rpmPerMPH
        return d
    }

    /// The profile in a Dragon Drive `dyno` object. Weights are rounded to 0.1 lb and the tank to 0.01 gal, so a
    /// round trip through kilograms and litres does not look like an edit.
    public static func profile(_ d: [String: Double]) -> VehicleProfile {
        func r(_ x: Double?, _ per: Double) -> Double? { x.map { ($0 * per).rounded() / per } }
        return VehicleProfile(curbWeightLb: r(d["curbKg"].map { $0 * lbPerKg }, 10),
                              driverCargoLb: r(d["loadKg"].map { $0 * lbPerKg }, 10),
                              tankGallons: r(d["tankL"].map { $0 / litresPerGallon }, 100),
                              dragCoefficient: d["cd"], frontalAreaM2: d["areaM2"], rollingResistance: d["crr"],
                              drivetrainLossPercent: d["lossPct"], throttlePercent: d["pedPct"], rpmPerMPH: d["rpmPerMph"])
    }

    /// Every key `dragonDrive(_:)` can write, so a field cleared here is cleared there too.
    public static let dragonDriveKeys = ["curbKg", "loadKg", "tankL", "cd", "areaM2", "crr", "lossPct", "pedPct", "rpmPerMph"]

    /// The names to store in Dragon Drive: the merged garage, with Dragon Drive's unnamed first car kept where it was
    /// (it stays in Dragon Drive only), and that car alone when the garage is empty, since Dragon Drive needs one.
    public static func dragonDriveNames(merged: [GarageCar], remote: [String]) -> [String] {
        var names = merged.map(\.name)
        if !names.contains(where: { key($0) == key(placeholder) }), let i = remote.firstIndex(of: placeholder) {
            names.insert(placeholder, at: min(i, names.count))
        }
        return names.isEmpty ? [placeholder] : names
    }

    /// The same cars, in the same order, with the same fields and photo times.
    public static func sameGarage(_ a: [GarageCar], _ b: [GarageCar]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.name == $1.name && same($0, $1) }
    }

    // MARK: Merging

    private static let fields: [WritableKeyPath<VehicleProfile, Double?>] = [
        \.curbWeightLb, \.driverCargoLb, \.tankGallons, \.dragCoefficient, \.frontalAreaM2, \.rollingResistance,
        \.drivetrainLossPercent, \.throttlePercent, \.rpmPerMPH,
    ]

    static func same(_ a: Double?, _ b: Double?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return abs(x - y) <= 1e-6 * max(1, abs(x), abs(y))
        default: return false
        }
    }

    static func same(_ a: GarageCar, _ b: GarageCar) -> Bool {
        same(a.photoAt, b.photoAt) && fields.allSatisfy { same(a.profile[keyPath: $0], b.profile[keyPath: $0]) }
    }

    /// One value: the side that changed it, or, when both did, the side edited last. With no base, a value set on one
    /// side only is kept.
    static func pick(_ b: Double??, _ l: Double?, _ r: Double?, localNewer: Bool) -> Double? {
        guard let b else {
            if l == nil { return r }
            if r == nil { return l }
            return localNewer ? l : r
        }
        if same(l, b) { return r }
        if same(r, b) { return l }
        return localNewer ? l : r
    }

    static func mergeCar(base: GarageCar?, local l: GarageCar, remote r: GarageCar, localNewer: Bool) -> GarageCar {
        var out = r   // Dragon Drive's name is kept, so its photo and other data stay under the same key there
        for f in fields {
            let b: Double?? = base.map { $0.profile[keyPath: f] }
            out.profile[keyPath: f] = pick(b, l.profile[keyPath: f], r.profile[keyPath: f], localNewer: localNewer)
        }
        out.photoAt = pick(base.map { $0.photoAt }, l.photoAt, r.photoAt, localNewer: localNewer)
        return out
    }

    /// The merged garage, in Dragon Drive's order with cars new on this phone after them.
    /// - Parameters:
    ///   - base: the garage after the last sync with this account, or nil for the first sync.
    ///   - localEditedAt, remoteEditedAt: when each side was last edited (ms), to settle a field both sides changed.
    public static func merge(base: [GarageCar]?, local: [GarageCar], remote: [GarageCar],
                             localEditedAt: Double, remoteEditedAt: Double) -> [GarageCar] {
        let localNewer = localEditedAt >= remoteEditedAt
        func find(_ list: [GarageCar]?, _ name: String) -> GarageCar? { list?.first { key($0.name) == key(name) } }
        let remote = remote.filter { r in
            // Dragon Drive's unnamed first car, with nothing on it, stays in Dragon Drive only.
            !(r.name == placeholder && r.profile.isEmpty && r.photoAt == nil && find(local, r.name) == nil && find(base, r.name) == nil)
        }
        var out: [GarageCar] = []
        for r in remote {
            let b = find(base, r.name)
            if let l = find(local, r.name) {
                out.append(mergeCar(base: b, local: l, remote: r, localNewer: localNewer))
            } else if let b, same(b, r) {
                continue   // deleted on this phone, unchanged in Dragon Drive since
            } else {
                out.append(r)   // new in Dragon Drive, or changed there after this phone deleted it
            }
        }
        for l in local where find(remote, l.name) == nil {
            if let b = find(base, l.name), same(b, l) { continue }   // deleted in Dragon Drive, unchanged here
            if out.contains(where: { key($0.name) == key(l.name) }) { continue }
            out.append(l)
        }
        return out
    }
}
