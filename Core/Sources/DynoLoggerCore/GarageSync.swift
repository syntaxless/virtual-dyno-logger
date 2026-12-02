import Foundation

/// One car as garage sync sees it: its name, its per-car dyno fields, when its photo was last set (milliseconds
/// since 1970, the way Dragon Drive stores `photoAt`; nil for no photo) and Dragon Drive's fixed id for it (`key`, which
/// never changes when the car is renamed; nil for a car that has never been synced).
public struct GarageCar: Codable, Equatable, Sendable {
    public var name: String
    public var profile: VehicleProfile
    public var photoAt: Double?
    public var key: String?

    public init(name: String, profile: VehicleProfile = VehicleProfile(), photoAt: Double? = nil, key: String? = nil) {
        self.name = name
        self.profile = profile
        self.photoAt = photoAt
        self.key = key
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
///
/// Cars are matched by their fixed `key` first, so a car renamed in Dragon Drive or on the dyno website is the same car
/// here (it takes the new name), and by name only for cars that have no key yet on one side.
public enum GarageSync {
    static let lbPerKg = 1 / 0.45359237
    static let litresPerGallon = 3.785411784

    /// Dragon Drive's first, unnamed car. It is not brought into the logger unless something is set on it.
    public static let placeholder = "My vehicle"

    /// Same car: names compared without case, spaces or punctuation, as the logger's profiles are.
    public static func key(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// Pairs each car in `a` with the same car in `b` (index in `a` to index in `b`): first by the fixed car key where
    /// both have one, then, among the cars still unpaired, by name for the cars with no key on one side.
    public static func pairs(_ a: [GarageCar], _ b: [GarageCar]) -> [Int: Int] {
        var out: [Int: Int] = [:]
        var used = Set<Int>()
        for (i, x) in a.enumerated() {
            guard let k = x.key, let j = b.indices.first(where: { !used.contains($0) && b[$0].key == k }) else { continue }
            out[i] = j
            used.insert(j)
        }
        for (i, x) in a.enumerated() where out[i] == nil {
            guard let j = b.indices.first(where: {
                !used.contains($0) && key(b[$0].name) == key(x.name) && (x.key == nil || b[$0].key == nil)
            }) else { continue }
            out[i] = j
            used.insert(j)
        }
        return out
    }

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
        d["tireWidthMm"] = p.tireWidthMm
        d["tireAspectPct"] = p.tireAspectPercent
        d["wheelIn"] = p.wheelInches
        d["gearRatio"] = p.gearRatio
        d["finalDrive"] = p.finalDrive
        d["fuelLbPerGal"] = p.fuelLbPerGallon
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
                              drivetrainLossPercent: d["lossPct"], throttlePercent: d["pedPct"], rpmPerMPH: d["rpmPerMph"],
                              tireWidthMm: d["tireWidthMm"], tireAspectPercent: d["tireAspectPct"], wheelInches: d["wheelIn"],
                              gearRatio: d["gearRatio"], finalDrive: d["finalDrive"],
                              fuelLbPerGallon: d["fuelLbPerGal"])
    }

    /// Every key `dragonDrive(_:)` can write, so a field cleared here is cleared there too.
    public static let dragonDriveKeys = ["curbKg", "loadKg", "tankL", "cd", "areaM2", "crr", "lossPct", "pedPct", "rpmPerMph",
                                                  "tireWidthMm", "tireAspectPct", "wheelIn", "gearRatio", "finalDrive",
                                                  "fuelLbPerGal"]

    /// The names to store in Dragon Drive: the merged garage, with Dragon Drive's unnamed first car kept where it was
    /// (it stays in Dragon Drive only), and that car alone when the garage is empty, since Dragon Drive needs one.
    public static func dragonDriveNames(merged: [GarageCar], remote: [String]) -> [String] {
        var names = merged.map(\.name)
        if !names.contains(where: { key($0) == key(placeholder) }), let i = remote.firstIndex(of: placeholder) {
            names.insert(placeholder, at: min(i, names.count))
        }
        return names.isEmpty ? [placeholder] : names
    }

    /// The same cars, in the same order, with the same names, keys, fields and photo times.
    public static func sameGarage(_ a: [GarageCar], _ b: [GarageCar]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.name == $1.name && $0.key == $1.key && same($0, $1) }
    }

    // MARK: Merging

    private static let fields: [WritableKeyPath<VehicleProfile, Double?>] = [
        \.curbWeightLb, \.driverCargoLb, \.tankGallons, \.dragCoefficient, \.frontalAreaM2, \.rollingResistance,
        \.drivetrainLossPercent, \.throttlePercent, \.rpmPerMPH, \.tireWidthMm, \.tireAspectPercent, \.wheelInches,
        \.gearRatio, \.finalDrive, \.fuelLbPerGallon,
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
        var out = r   // Dragon Drive's name is kept, so its photo and other data stay under the same name there
        if out.key == nil { out.key = l.key }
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
        let base0 = base ?? []
        let rl0 = pairs(remote, local), rb0 = pairs(remote, base0)
        let remote = remote.enumerated().filter { i, r in
            // Dragon Drive's unnamed first car, with nothing on it, stays in Dragon Drive only.
            !(r.name == placeholder && r.profile.isEmpty && r.photoAt == nil && rl0[i] == nil && rb0[i] == nil)
        }.map(\.element)
        let rl = pairs(remote, local), rb = pairs(remote, base0), lb = pairs(local, base0)
        let paired = Set(rl.values)
        var out: [GarageCar] = []
        for (i, r) in remote.enumerated() {
            let b = rb[i].map { base0[$0] }
            if let j = rl[i] {
                out.append(mergeCar(base: b, local: local[j], remote: r, localNewer: localNewer))
            } else if let b, same(b, r) {
                continue   // deleted on this phone, unchanged in Dragon Drive since
            } else {
                out.append(r)   // new in Dragon Drive, or changed there after this phone deleted it
            }
        }
        for (j, l) in local.enumerated() where !paired.contains(j) {
            if let b = lb[j].map({ base0[$0] }), same(b, l) { continue }   // deleted in Dragon Drive, unchanged here
            if out.contains(where: { key($0.name) == key(l.name) }) { continue }
            out.append(l)
        }
        return out
    }
}
