import Foundation
import Security

/// Optional link to a Dragon Drive account (dragondrive.turboloser.co), the one account shared by Dragon Drive, this app
/// and the Virtual Dyno website. Signed in, the garage syncs with the account's (GarageSyncer, dragon-drive
/// supabase/garage-sync.sql), and a run's dyno chart can go to the person's Dragon Drive feed. Dyno Logger has no feed,
/// followers or comments of its own: posting writes one row to Dragon Drive's `drives` table with kind 'dyno'
/// (dragon-drive supabase/dyno.sql), and Dragon Drive shows it.
///
/// Sign-in is Dragon Drive's own email code (Supabase email OTP); a new email makes a new account, which needs no
/// @handle until it posts. The session is kept in the Keychain on this iPhone.
@MainActor
final class DragonDrive: ObservableObject {
    static let shared = DragonDrive()

    /// Dragon Drive's Supabase project. The key is Supabase's publishable key, the same one the Dragon Drive web app
    /// ships; what it can reach is limited by Dragon Drive's row-level security.
    private static let url = URL(string: "https://wvvqxedrjyqgvjmdzsws.supabase.co")!
    private static let key = "sb_publishable_4vr932RNVitzY40hs4g0nA_xfH_KX2J"

    struct Session: Codable {
        var access: String
        var refresh: String
        var expires: Date
        var user: String
        var email: String
        var handle: String?
    }

    enum Visibility: String { case followers, `public` }

    struct DriveError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    @Published private(set) var session: Session?

    var signedIn: Bool { session != nil }

    private init() { session = Keychain.read() }

    // MARK: Sign-in

    /// Emails a sign-in code, making the account if the email has none yet.
    func sendCode(to email: String) async throws {
        let (data, response) = try await request("auth/v1/otp", body: ["email": email, "create_user": true])
        guard ok(response) else {
            throw DriveError(message: Self.message(data) ?? "Dragon Drive couldn't send the code.")
        }
    }

    /// Signs in with the code from the email. Posting needs a Dragon Drive @handle; syncing the garage does not.
    func verify(email: String, code: String) async throws {
        let body: [String: Any] = ["type": "email", "email": email, "token": code.filter { !$0.isWhitespace }]
        let (data, response) = try await request("auth/v1/verify", body: body)
        guard ok(response), var s = Self.session(from: data, email: email) else {
            throw DriveError(message: Self.message(data) ?? "That code didn't work. Check it, or ask for a new one.")
        }
        s.handle = try? await handle(for: s)
        keep(s)
    }

    /// Password sign-in, for accounts given a password in Dragon Drive's Supabase dashboard (App Review's demo account).
    func signIn(email: String, password: String) async throws {
        let (data, response) = try await request("auth/v1/token?grant_type=password", body: ["email": email, "password": password])
        guard ok(response), var s = Self.session(from: data, email: email) else {
            throw DriveError(message: Self.message(data) ?? "That email and password didn't work.")
        }
        s.handle = try? await handle(for: s)
        keep(s)
    }

    func signOut() {
        if let s = session {
            var r = URLRequest(url: Self.url.appendingPathComponent("auth/v1/logout"))
            r.httpMethod = "POST"
            r.setValue(Self.key, forHTTPHeaderField: "apikey")
            r.setValue("Bearer " + s.access, forHTTPHeaderField: "Authorization")
            Task { _ = try? await URLSession.shared.data(for: r) }
        }
        keep(nil)
    }

    // MARK: Posting

    /// What a post carries: the dyno's peaks for the shown pull and its curve, with the chart link.
    struct Run {
        var id: String
        var title: String
        var vehicle: String
        var start: Date
        var peaks: DynoBridge.Peaks
        var curve: [[Double?]]
        var link: String?
        var conditions: String?
    }

    /// Posts a run to the person's Dragon Drive feed. Posting the same run again replaces it.
    func post(_ run: Run, visibility: Visibility) async throws {
        guard let token = try await accessToken(), var s = session else { throw DriveError(message: "Sign in to Dragon Drive on the Profile tab first.") }
        if s.handle == nil, let h = try? await handle(for: s) {
            s.handle = h
            keep(s)
        }
        guard s.handle != nil else {
            throw DriveError(message: "Posting needs a Dragon Drive @handle. Open Dragon Drive, pick one on your profile, then post again.")
        }
        let p = run.peaks
        let curve: [[Any]] = Self.thin(run.curve, to: 80).map { row in
            row.map { v -> Any in
                if let v { return v }
                return NSNull()
            }
        }
        var stats: [String: Any] = ["hp": round1(p.hp), "whp": round1(p.wheelHP), "axis": p.axis, "hpAt": p.hpAt.rounded(),
                                    "pull": p.pull, "pulls": p.pulls, "curve": curve]
        if let t = p.torque { stats["tq"] = round1(t) }
        if let t = p.torqueAt { stats["tqAt"] = t.rounded() }
        if let b = p.boost { stats["boost"] = round1(b) }
        if let l = run.link, l.hasPrefix("https://dyno.turboloser.co/#c="), l.count < 16000 { stats["link"] = l }
        if let k = run.conditions?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty { stats["k"] = String(k.prefix(300)) }
        let iso = ISO8601DateFormatter()
        let row: [String: Any] = [
            "id": "dyno-" + run.id, "kind": "dyno", "title": String(run.title.prefix(120)), "vehicle": String(run.vehicle.prefix(80)),
            "source": "Dyno Logger", "start": iso.string(from: run.start), "visibility": visibility.rawValue,
            "stats": stats, "pts": [Any](), "body": "", "photo": false,
        ]
        let (data, response) = try await request("rest/v1/drives?on_conflict=id", body: row, token: token,
                                                 extra: ["Prefer": "resolution=merge-duplicates,return=minimal"])
        guard ok(response) else {
            let m = Self.message(data) ?? ""
            if m.contains("drives_kind_check") || m.contains("kind") {
                throw DriveError(message: "Dragon Drive isn't ready for dyno runs yet (its dyno.sql hasn't been run).")
            }
            throw DriveError(message: m.isEmpty ? "Dragon Drive didn't take the run. Try again." : m)
        }
    }

    // MARK: Garage

    /// The account's garage as Dragon Drive stores it: `at` is its settingsAt (ms), `vehicles` the names in order and
    /// `garage` each car's entry, kept whole so what this app doesn't know about goes back unchanged.
    struct RemoteGarage {
        var at: Double = 0
        var vehicles: [String] = []
        var garage: [String: Any] = [:]
    }

    /// Reads only the garage out of the account's Dragon Drive data, not its drives.
    func fetchGarage() async throws -> RemoteGarage {
        guard let token = try await accessToken(), let s = session else { throw DriveError(message: "Signed out of Dragon Drive.") }
        let path = "rest/v1/snapshots?select=at:data-%3EsettingsAt,vehicles:data-%3Esettings-%3Evehicles,garage:data-%3Esettings-%3Egarage&user_id=eq." + s.user
        let (data, response) = try await send(path, method: "GET", token: token)
        guard ok(response), let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw DriveError(message: Self.message(data) ?? "Couldn't read the Dragon Drive garage.")
        }
        guard let row = rows.first else { return RemoteGarage() }
        return RemoteGarage(at: (row["at"] as? NSNumber)?.doubleValue ?? 0,
                            vehicles: (row["vehicles"] as? [Any])?.compactMap { $0 as? String } ?? [],
                            garage: row["garage"] as? [String: Any] ?? [:])
    }

    enum PutResult: String { case ok, stale, none }

    /// Replaces the account's garage, only if nothing changed it since `baseAt` (garage-sync.sql's garage_put).
    func putGarage(baseAt: Double, at: Double, vehicles: [String], garage: [String: Any]) async throws -> PutResult {
        guard let token = try await accessToken() else { throw DriveError(message: "Signed out of Dragon Drive.") }
        let body: [String: Any] = ["base_at": baseAt, "at": at, "vehicles": vehicles, "garage": garage]
        let (data, response) = try await request("rest/v1/rpc/garage_put", body: body, token: token)
        guard ok(response) else {
            let m = Self.message(data) ?? ""
            if m.contains("garage_put") || (response as? HTTPURLResponse)?.statusCode == 404 {
                throw DriveError(message: "Dragon Drive isn't ready for garage sync yet (its garage-sync.sql hasn't been run).")
            }
            throw DriveError(message: m.isEmpty ? "Dragon Drive didn't take the garage. It will try again." : m)
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\" \n"))
        return PutResult(rawValue: text) ?? .ok
    }

    /// A car's cover photo in the account's private photo store, where Dragon Drive keeps it ("veh:<name>").
    private func coverPath(_ car: String, _ user: String) -> String {
        // Dragon Drive names the file with encodeURIComponent, so the same characters are left alone here.
        let keep = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return user + "/" + (("veh:" + car).addingPercentEncoding(withAllowedCharacters: keep) ?? car)
    }

    func downloadCover(_ car: String) async throws -> Data? {
        guard let token = try await accessToken(), let s = session else { return nil }
        let (data, response) = try await send("storage/v1/object/authenticated/photos/" + coverPath(car, s.user), method: "GET", token: token)
        return ok(response) && !data.isEmpty ? data : nil
    }

    func uploadCover(_ car: String, jpeg: Data) async throws -> Bool {
        guard let token = try await accessToken(), let s = session else { return false }
        let (_, response) = try await send("storage/v1/object/photos/" + coverPath(car, s.user), method: "POST", token: token,
                                           body: jpeg, headers: ["Content-Type": "image/jpeg", "x-upsert": "true"])
        return ok(response)
    }

    func deleteCover(_ car: String) async {
        guard let token = try? await accessToken(), let s = session else { return }
        let id = s.user + "/veh:" + car
        let body = try? JSONSerialization.data(withJSONObject: ["prefixes": [id]])
        _ = try? await send("storage/v1/object/photos", method: "DELETE", token: token, body: body,
                            headers: ["Content-Type": "application/json"])
    }

    // MARK: Runs as drives

    enum AddResult: String { case ok, exists, deleted, none }

    /// Adds a run to the account's Dragon Drive drives (dragon-drive supabase/drive-add.sql), stored private. Sending the
    /// same run again does nothing; a run deleted in Dragon Drive is not added back.
    func addDrive(_ drive: [String: Any]) async throws -> AddResult {
        guard let token = try await accessToken() else { throw DriveError(message: "Sign in to Dragon Drive on the Profile tab first.") }
        let (data, response) = try await request("rest/v1/rpc/drive_add", body: ["d": drive], token: token)
        guard ok(response) else {
            let m = Self.message(data) ?? ""
            if m.contains("drive_add") || (response as? HTTPURLResponse)?.statusCode == 404 {
                throw DriveError(message: "Dragon Drive isn't ready for runs yet (its drive-add.sql hasn't been run).")
            }
            throw DriveError(message: m.isEmpty ? "Dragon Drive didn't take the run. Try again." : m)
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\" \n"))
        return AddResult(rawValue: text) ?? .ok
    }

    /// For each drive id: "have", "deleted" or "missing" in the account's Dragon Drive data.
    func driveStatus(_ ids: [String]) async throws -> [String: String] {
        guard !ids.isEmpty, let token = try await accessToken() else { return [:] }
        let (data, response) = try await request("rest/v1/rpc/drive_status", body: ["ids": ids], token: token)
        guard ok(response), let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var out: [String: String] = [:]
        for r in rows { if let i = r["id"] as? String, let s = r["status"] as? String { out[i] = s } }
        return out
    }

    // MARK: Plumbing

    private func send(_ path: String, method: String, token: String, body: Data? = nil,
                      headers: [String: String] = [:]) async throws -> (Data, URLResponse) {
        var r = URLRequest(url: URL(string: Self.url.absoluteString + "/" + path)!)
        r.httpMethod = method
        r.timeoutInterval = 30
        r.setValue(Self.key, forHTTPHeaderField: "apikey")
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = body
        do { return try await URLSession.shared.data(for: r) } catch {
            throw DriveError(message: "Couldn't reach Dragon Drive. Check the connection and try again.")
        }
    }

    private func keep(_ s: Session?) {
        session = s
        Keychain.write(s)
    }

    /// A current access token, refreshed when it is about to run out. Nil (and signed out) when the refresh is refused.
    private func accessToken() async throws -> String? {
        guard var s = session else { return nil }
        if s.expires.timeIntervalSinceNow > 60 { return s.access }
        let (data, response) = try await request("auth/v1/token?grant_type=refresh_token", body: ["refresh_token": s.refresh])
        guard ok(response), let fresh = Self.session(from: data, email: s.email) else {
            if let h = response as? HTTPURLResponse, (400..<500).contains(h.statusCode) { keep(nil) }
            return nil
        }
        let handle = s.handle
        s = fresh
        s.handle = handle
        keep(s)
        return s.access
    }

    private func handle(for s: Session) async throws -> String? {
        var r = URLRequest(url: URL(string: Self.url.absoluteString + "/rest/v1/profiles?select=handle&id=eq." + s.user)!)
        r.setValue(Self.key, forHTTPHeaderField: "apikey")
        r.setValue("Bearer " + s.access, forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: r)
        let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        return rows?.first?["handle"] as? String
    }

    private func request(_ path: String, body: Any, token: String? = nil, extra: [String: String] = [:]) async throws -> (Data, URLResponse) {
        var r = URLRequest(url: URL(string: Self.url.absoluteString + "/" + path)!)
        r.httpMethod = "POST"
        r.timeoutInterval = 20
        r.setValue(Self.key, forHTTPHeaderField: "apikey")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        for (k, v) in extra { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        do { return try await URLSession.shared.data(for: r) } catch {
            throw DriveError(message: "Couldn't reach Dragon Drive. Check the connection and try again.")
        }
    }

    private func ok(_ r: URLResponse) -> Bool { ((r as? HTTPURLResponse)?.statusCode ?? 0) / 100 == 2 }
    private func round1(_ x: Double) -> Double { (x * 10).rounded() / 10 }

    private static func message(_ data: Data) -> String? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (j["msg"] ?? j["message"] ?? j["error_description"]) as? String
    }

    private static func session(from data: Data, email: String) -> Session? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = j["access_token"] as? String, let refresh = j["refresh_token"] as? String,
              let user = (j["user"] as? [String: Any])?["id"] as? String else { return nil }
        let life = (j["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return Session(access: access, refresh: refresh, expires: Date().addingTimeInterval(life), user: user,
                       email: ((j["user"] as? [String: Any])?["email"] as? String) ?? email)
    }

    /// Keeps at most `n` evenly spaced points of the curve, first and last included.
    static func thin(_ c: [[Double?]], to n: Int) -> [[Double?]] {
        guard c.count > n, n > 1 else { return c }
        return (0..<n).map { c[Int((Double($0) * Double(c.count - 1) / Double(n - 1)).rounded())] }
    }
}

/// The Dragon Drive session in the Keychain (this device only, readable after the first unlock so a post can finish
/// with the screen off).
private enum Keychain {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "co.turboloser.dragondrive",
                                               kSecAttrAccount as String: "session"]

    static func read() -> DragonDrive.Session? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(DragonDrive.Session.self, from: data)
    }

    static func write(_ s: DragonDrive.Session?) {
        SecItemDelete(query as CFDictionary)
        guard let s else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(s) else { return }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
