import DynoLoggerCore
import Foundation
import TurboloserKit

/// A run is a drive: the same kind of recording as a Dragon Drive drive, only usually shorter. Its distance, speeds and
/// timed runs (0-60, 60-130, 1/8 and 1/4 mile, found anywhere in the run, as Dragon Drive finds them in a drive) come from
/// TurboloserKit's DriveStats, the same numbers Dragon Drive's analyze() gives. A run the owner picks can be added to
/// Dragon Drive as a private drive, so its route is on the Routes map (dragon-drive supabase/drive-add.sql and
/// contract/README.md "Drives from the logger").
enum RunDrive {
    /// The track in Dragon Drive's point format; speeds the GPS did not give are worked out from the positions.
    static func points(_ track: [TrackPoint]) -> [DrivePoint] {
        var given: [Bool] = []
        var last: Date?
        var pts: [DrivePoint] = []
        for p in track where p.latitude.isFinite && p.longitude.isFinite {
            if let l = last, p.time <= l { continue }
            last = p.time
            given.append(p.speed != nil)
            pts.append(DrivePoint(latitude: p.latitude, longitude: p.longitude, time: (p.time.timeIntervalSince1970 * 1000).rounded(),
                                  speed: p.speed ?? 0, altitude: p.altitude))
        }
        return DriveStats.fillSpeeds(pts, given: given)
    }

    static func figures(_ s: DriveStats) -> SessionSummary.DriveFigures {
        SessionSummary.DriveFigures(distance: s.dist, moving: s.moving, topSpeed: s.max,
                                    zeroTo60: s.best(.zeroTo60)?.t, sixtyTo130: s.best(.sixtyTo130)?.t,
                                    eighth: s.best(.eighth)?.t, quarter: s.best(.quarter)?.t, quarterTrap: s.best(.quarter)?.trap)
    }

    /// Nil when the track has fewer than two points.
    static func figures(_ track: [TrackPoint]) -> SessionSummary.DriveFigures? {
        let p = points(track)
        return p.count < 2 ? nil : figures(DriveStats(p))
    }

    static func track(_ s: StoredSession) -> [TrackPoint] {
        guard let url = s.track, let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return GPX.points(text)
    }

    static func id(_ s: StoredSession) -> String { "dl-" + s.name }

    /// The run as a Dragon Drive drive: {id, title, vehicle, source, start, pts, stats}, plus the dyno's peaks under
    /// `dyno` (Dragon Drive keeps keys it does not use, so a later version can show them on the drive). Nil with no track.
    static func drive(_ s: StoredSession) -> [String: Any]? {
        let pts = points(track(s))
        guard pts.count >= 2, let m = s.summary,
              let statsData = try? JSONEncoder().encode(DriveStats(pts)),
              let stats = try? JSONSerialization.jsonObject(with: statsData) else { return nil }
        let thin: [[Any]] = DriveStats.thin(pts).map { p in p.array.map { $0.map { $0 as Any } ?? NSNull() } }
        let h = Calendar.current.component(.hour, from: m.start)
        var title = (h < 11 ? "Morning" : h < 14 ? "Midday" : h < 18 ? "Afternoon" : "Evening") + " run"
        if let d = m.dyno { title += " · " + d.short }
        var out: [String: Any] = [
            "id": id(s), "who": "me", "title": title, "vehicle": String(m.vehicle.prefix(80)),
            "source": "Dyno Logger" + (m.trackSource.map { " · " + $0 } ?? ""), "start": pts[0].time,
            "pts": thin, "stats": stats,
        ]
        if let d = m.dyno {
            var peaks: [String: Any] = ["hp": d.hp, "hpAt": d.hpAt, "whp": d.wheelHP, "axis": d.axis, "pull": d.pull, "pulls": d.pulls]
            if let t = d.torque { peaks["tq"] = t }
            if let b = d.boost { peaks["boost"] = b }
            // Every pull with its place on the route: t0 and t1 are seconds from the run's start (the drive's first point is
            // the GPS start, so the time is the run's start plus t0).
            if let all = m.pulls, !all.isEmpty {
                peaks["each"] = all.map { p -> [String: Any] in
                    var o: [String: Any] = ["pull": p.pull, "hp": p.hp, "hpAt": p.hpAt, "whp": p.wheelHP, "t0": p.start, "t1": p.end,
                                            "at": m.start.timeIntervalSince1970 * 1000 + p.start * 1000]
                    if let t = p.torque { o["tq"] = t }
                    if let b = p.boost { o["boost"] = b }
                    return o
                }
            }
            out["dyno"] = peaks
        }
        return out
    }
}

/// Adds runs to Dragon Drive when the owner picks them (one run, or every run not sent yet, including runs recorded
/// before signing in), and checks later that Dragon Drive still has them: Dragon Drive writes its whole account at once,
/// so a run added while another device was syncing can be dropped, and is then sent again. Nothing is sent otherwise.
@MainActor
final class RunDriveSync: ObservableObject {
    static let shared = RunDriveSync()
    @Published private(set) var busy = false
    @Published private(set) var status: String?
    @Published private(set) var failed = false

    /// Runs with a GPS track not yet sent (and not deleted in Dragon Drive).
    static func unsent(_ all: [StoredSession]) -> [StoredSession] {
        all.filter { $0.track != nil && $0.summary != nil && $0.summary?.dragonDrive == nil }
    }

    func add(_ runs: [StoredSession]) async {
        guard !busy, !runs.isEmpty else { return }
        busy = true
        failed = false
        defer { busy = false }
        var added = 0, gone = 0
        for (i, r) in runs.enumerated() {
            status = runs.count > 1 ? "Adding run \(i + 1) of \(runs.count)..." : "Adding the run..."
            // Worked out off the main thread (a long RaceBox track is tens of thousands of points); JSON crosses back.
            let json = await Task.detached { RunDrive.drive(r).flatMap { try? JSONSerialization.data(withJSONObject: $0) } }.value
            guard let json, let d = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { continue }
            do {
                switch try await DragonDrive.shared.addDrive(d) {
                case .ok, .exists, .none: mark(r, "sent"); added += 1
                case .deleted: mark(r, "deleted"); gone += 1
                }
            } catch {
                failed = true
                status = error.localizedDescription
                AppServices.shared.sessions.reload()
                return
            }
        }
        AppServices.shared.sessions.reload()
        status = (added == 1 ? "Added to Dragon Drive" : "\(added) runs added to Dragon Drive")
            + " as private drives. Open Dragon Drive to see the route" + (added == 1 ? "" : "s") + " and share if you like."
            + (gone > 0 ? " \(gone) you deleted there stay deleted." : "")
    }

    /// Asks Dragon Drive which sent runs it still has, and sends any it lost again.
    func recheck() async {
        guard DragonDrive.shared.signedIn, !busy else { return }
        let sent = AppServices.shared.sessions.sessions.filter { $0.summary?.dragonDrive == "sent" }
        guard let st = try? await DragonDrive.shared.driveStatus(sent.map(RunDrive.id)) else { return }
        var lost: [StoredSession] = []
        for r in sent {
            switch st[RunDrive.id(r)] {
            case "deleted": mark(r, "deleted")
            case "missing": lost.append(r)
            default: break
            }
        }
        if lost.isEmpty { AppServices.shared.sessions.reload() } else { await add(lost) }
    }

    private func mark(_ r: StoredSession, _ value: String) {
        try? SessionFiles.updateSummary(in: r.folder) { $0.dragonDrive = value }
    }
}
