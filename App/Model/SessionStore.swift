import DynoLoggerCore
import Foundation

struct StoredSession: Identifiable, Hashable {
    let folder: URL
    let summary: SessionSummary?
    let engineLog: URL?
    let track: URL?
    var id: URL { folder }
    var name: String { folder.lastPathComponent }

    static func == (a: StoredSession, b: StoredSession) -> Bool { a.folder == b.folder }
    func hash(into h: inout Hasher) { h.combine(folder) }
}

/// The saved runs, one folder each under Documents/Sessions (visible in the Files app).
@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [StoredSession] = []

    let root: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Sessions", isDirectory: true)
    }()

    init() { reload() }

    func reload() {
        let fm = FileManager.default
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        sessions = folders.filter(\.hasDirectoryPath).map { f in
            let files = (try? fm.contentsOfDirectory(at: f, includingPropertiesForKeys: nil)) ?? []
            let summary = (try? Data(contentsOf: f.appendingPathComponent("session.json")))
                .flatMap { try? dec.decode(SessionSummary.self, from: $0) }
            return StoredSession(folder: f, summary: summary,
                                 engineLog: files.first { $0.pathExtension == "csv" },
                                 track: files.first { $0.pathExtension == "gpx" })
        }
        .sorted { ($0.summary?.start ?? .distantPast) > ($1.summary?.start ?? .distantPast) }
        workOutDrives()
    }

    /// Folders already worked out (or tried) this launch, so a track with no usable points is not read again.
    private var drivesTried: Set<String> = []

    /// Runs saved before drive stats existed get them from their GPX file, in the background, once.
    private func workOutDrives() {
        let todo = sessions.filter { $0.summary != nil && $0.summary?.drive == nil && $0.track != nil && !drivesTried.contains($0.name) }
        guard !todo.isEmpty else { return }
        for s in todo { drivesTried.insert(s.name) }
        Task {
            var changed = false
            for s in todo {
                let f = await Task.detached { RunDrive.figures(RunDrive.track(s)) }.value
                guard let f else { continue }
                try? SessionFiles.updateSummary(in: s.folder) { $0.drive = f }
                changed = true
            }
            if changed { reload() }
        }
    }

    func delete(_ s: StoredSession) {
        try? FileManager.default.removeItem(at: s.folder)
        reload()
    }
}
