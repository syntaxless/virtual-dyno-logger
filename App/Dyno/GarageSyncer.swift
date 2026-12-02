import DynoLoggerCore
import Foundation

/// Keeps the garage the same here, in Dragon Drive and on the Virtual Dyno website, through the Dragon Drive account
/// (the one account all three share). Only while signed in and with "Sync my garage" on; signed out, the garage stays on
/// this iPhone as before.
///
/// A sync reads only the garage from the account, merges it with this phone's (GarageSync.merge: three-way, field by
/// field, against the garage after the last sync), sends the cover photos that are newer here, writes the garage back
/// with garage_put (which refuses if Dragon Drive changed it in the meantime, and the sync then starts over), and then
/// brings the merged cars, their fields and newer photos onto this phone. Cars made here start private on the Dragon
/// Drive profile.
@MainActor
final class GarageSyncer: ObservableObject {
    static let shared = GarageSyncer()

    static let enabledKey = "garageSync"
    private static let baseKey = "garageSyncBase"
    private static let baseUserKey = "garageSyncUser"
    private static let editedKey = "garageEditedAt"

    /// One line for the Profile tab, such as "Garage synced 10:42 AM".
    @Published private(set) var status: String?
    @Published private(set) var failed = false
    /// Goes up when a sync changed the garage on this phone, so views showing it redraw.
    @Published private(set) var revision = 0

    private var running = false
    private var again = false
    private var soon: Task<Void, Never>?

    private var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }

    private static func now() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }

    /// Call after any change to the garage on this phone: a car added, edited or deleted, or a photo changed.
    func touched() {
        UserDefaults.standard.set(Self.now(), forKey: Self.editedKey)
        syncSoon()
    }

    /// Syncs in a couple of seconds, so a burst of edits makes one sync.
    func syncSoon(after seconds: Double = 2) {
        soon?.cancel()
        soon = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    /// Forgets the last sync, so the next account starts by adding the two garages together. The cars stay here.
    func signedOut() {
        UserDefaults.standard.removeObject(forKey: Self.baseKey)
        UserDefaults.standard.removeObject(forKey: Self.baseUserKey)
        status = nil
        failed = false
    }

    func sync() async {
        let dd = DragonDrive.shared
        guard enabled, let user = dd.session?.user, !Demo.isOn else { return }
        guard !AppServices.shared.recorder.isRecording else { return }   // the current car can't change mid-run
        if running { again = true; return }
        running = true
        defer {
            running = false
            if again { again = false; syncSoon(after: 0.5) }
        }
        do {
            for _ in 0..<3 {
                if try await attempt(dd, user: user) {
                    status = "Garage synced " + Date().formatted(date: .omitted, time: .shortened)
                    failed = false
                    return
                }
            }
            status = "Garage changed in Dragon Drive while syncing. It will try again."
            failed = true
            syncSoon(after: 30)
        } catch {
            status = error.localizedDescription
            failed = true
        }
    }

    // MARK: One pass

    /// Returns false when Dragon Drive changed the garage while this pass ran, so it should start over.
    private func attempt(_ dd: DragonDrive, user: String) async throws -> Bool {
        let remote = try await dd.fetchGarage()
        let remoteCars = remote.vehicles.map { name -> GarageCar in
            let entry = remote.garage[name] as? [String: Any] ?? [:]
            var dyno: [String: Double] = [:]
            for (k, v) in entry["dyno"] as? [String: Any] ?? [:] { if let n = v as? NSNumber { dyno[k] = n.doubleValue } }
            return GarageCar(name: name, profile: GarageSync.profile(dyno), photoAt: (entry["photoAt"] as? NSNumber)?.doubleValue,
                             key: entry["key"] as? String)
        }
        let local = localCars()
        let base = UserDefaults.standard.string(forKey: Self.baseUserKey) == user ? storedBase() : nil
        var merged = GarageSync.merge(base: base, local: local, remote: remoteCars,
                                      localEditedAt: UserDefaults.standard.double(forKey: Self.editedKey), remoteEditedAt: remote.at)
        // The same car here and in the account: by its fixed key, else by name.
        let ml = GarageSync.pairs(merged, local), mr = GarageSync.pairs(merged, remoteCars)

        // Photos newer here go up first, so Dragon Drive never points at a photo that isn't there yet. One that fails
        // to go up keeps the account's time there and is left alone here, so it counts as still changed next time.
        var unsent = Set<String>()
        for i in merged.indices {
            let m = merged[i]
            let r = mr[i].map { remoteCars[$0] }
            guard let t = m.photoAt, let l = ml[i].map({ local[$0] }), l.photoAt == t, r?.photoAt != t else { continue }
            var sent = false
            if let jpeg = CarPhotos.data(for: l.name) { sent = (try? await dd.uploadCover(m.name, jpeg: jpeg)) ?? false }
            if !sent {
                merged[i].photoAt = r?.photoAt
                unsent.insert(GarageSync.key(m.name))
            }
        }

        // Write the garage back when it differs from the account's (Dragon Drive's unnamed first car aside).
        let shown = remoteCars.enumerated().filter { j, r in r.name != GarageSync.placeholder || mr.values.contains(j) }.map(\.element)
        if !GarageSync.sameGarage(merged, shown) {
            let names = GarageSync.dragonDriveNames(merged: merged, remote: remote.vehicles)
            var garage = remote.garage
            for name in remote.vehicles where !names.contains(name) {
                garage.removeValue(forKey: name)
                await dd.deleteCover(name)
            }
            for i in merged.indices {
                // A car new to the account gets a fixed key (one made here keeps the key it may already have).
                var entry = remote.garage[merged[i].name] as? [String: Any] ?? ["priv": true]
                if entry["key"] as? String == nil { entry["key"] = merged[i].key ?? Self.newKey() }
                merged[i].key = entry["key"] as? String
                let m = merged[i]
                var dyno = entry["dyno"] as? [String: Any] ?? [:]
                let fields = GarageSync.dragonDrive(m.profile)
                for k in GarageSync.dragonDriveKeys {
                    if let v = fields[k] { dyno[k] = v } else { dyno.removeValue(forKey: k) }
                }
                if dyno.isEmpty { entry.removeValue(forKey: "dyno") } else { entry["dyno"] = dyno }
                if let t = m.photoAt { entry["photoAt"] = t } else { entry.removeValue(forKey: "photoAt") }
                garage[m.name] = entry
            }
            switch try await dd.putGarage(baseAt: remote.at, at: Self.now(), vehicles: names, garage: garage) {
            case .stale: return false
            case .ok, .none: break
            }
        }

        // Bring the merged garage onto this phone. A car renamed in another app takes its new name here, with its
        // details and photo, and runs recorded under the old name still find it (Garage.current).
        let d = UserDefaults.standard
        var kept = merged
        var changed = false
        let moves = merged.indices.compactMap { i -> (from: GarageCar, to: String, photo: Data?)? in
            guard let l = ml[i].map({ local[$0] }), !Garage.same(l.name, merged[i].name) else { return nil }
            return (l, merged[i].name, CarPhotos.data(for: l.name))
        }
        let wasCurrent = d.string(forKey: "vehicle") ?? ""
        for m in moves {   // all old names out first, so two cars that swapped names don't overwrite each other
            CarPhotos.remove(for: m.from.name)
            VehicleProfiles.remove(for: m.from.name)
        }
        for m in moves {
            if let t = m.from.photoAt, let data = m.photo { CarPhotos.store(data, at: t, for: m.to) }
            Garage.renamed(m.from.name, to: m.to)
            if Garage.same(wasCurrent, m.from.name) { d.set(m.to, forKey: "vehicle") }
            changed = true
        }
        for (i, m) in merged.enumerated() {
            let l = ml[i].map { local[$0] }
            if l?.profile != m.profile || l?.name != m.name { changed = true }
            VehicleProfiles.save(m.profile, for: m.name)
            if unsent.contains(GarageSync.key(m.name)) { continue }
            if let t = m.photoAt {
                guard l?.photoAt != t else { continue }
                if let data = try? await dd.downloadCover(m.name) {
                    CarPhotos.store(data, at: t, for: m.name)
                    changed = true
                } else {
                    kept[i].photoAt = l?.photoAt   // try again next time
                }
            } else if l?.photoAt != nil {
                CarPhotos.remove(for: m.name)
                changed = true
            }
        }
        let stays = Set(ml.values)
        for (j, l) in local.enumerated() where !stays.contains(j) && !merged.contains(where: { Garage.same($0.name, l.name) }) {
            VehicleProfiles.remove(for: l.name)
            CarPhotos.remove(for: l.name)
            changed = true
        }
        let current = d.string(forKey: "vehicle") ?? ""
        d.set(Garage.join(merged.map(\.name)), forKey: Garage.key)
        Garage.setKeys(Dictionary(merged.compactMap { m in m.key.map { (m.name, $0) } }, uniquingKeysWith: { a, _ in a }))
        if let same = merged.first(where: { Garage.same($0.name, current) }) { if same.name != current { d.set(same.name, forKey: "vehicle") } }
        else { d.set(merged.first?.name ?? "", forKey: "vehicle") }
        if changed { revision += 1 }
        if let data = try? JSONEncoder().encode(kept) {
            d.set(data, forKey: Self.baseKey)
            d.set(user, forKey: Self.baseUserKey)
        }
        return true
    }

    private func localCars() -> [GarageCar] {
        let d = UserDefaults.standard
        return Garage.cars(d.string(forKey: Garage.key) ?? "", current: d.string(forKey: "vehicle") ?? "").map {
            GarageCar(name: $0, profile: VehicleProfiles.profile(for: $0) ?? VehicleProfile(), photoAt: CarPhotos.time(for: $0),
                      key: Garage.carKey(for: $0))
        }
    }

    private func storedBase() -> [GarageCar]? {
        UserDefaults.standard.data(forKey: Self.baseKey).flatMap { try? JSONDecoder().decode([GarageCar].self, from: $0) }
    }

    /// Dragon Drive's per-car key (used in the names of its public photos).
    private static func newKey() -> String { String(UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(12)) }
}
