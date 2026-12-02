import DynoLoggerCore
import Foundation
import UIKit
import WebKit

/// The Dyno tab's web view and its two-way link with the bundled Virtual Dyno page (App/Resources/Dyno, copied in by
/// tools/bundle_dyno.sh). The app hands the page a run with the page's `dynoRun()`, the same as loading the log and the GPS
/// file in its upload boxes, and the page answers with the shown pull's peaks through the "dyno" message handler.
///
/// One web view lives for the whole app, so switching tabs keeps the dyno as it was. The page is a local file: it works
/// with no signal (weather lookups still need one), and GoatCounter never counts it, because it only counts on
/// dyno.turboloser.co.
@MainActor
final class DynoBridge: NSObject, ObservableObject {
    /// What the page sent last: the shown pull's peaks, or nil before any run and when it found no pull. They are saved
    /// with the run (session.json), so Runs, Siri and the car screen can show them.
    typealias Peaks = SessionSummary.DynoPeaks

    struct Shared: Identifiable {
        let url: URL
        var id: URL { url }
    }

    @Published private(set) var peaks: Peaks?
    /// Every pull the page found in the run, each with its own peaks (the page's `all`); saved with the run.
    @Published private(set) var pullResults: [SessionSummary.PullResult] = []
    /// The page's Car & Conditions fields for the run on it, each with where its value came from (log, GPS, weather,
    /// coast-down, garage, typed or default), and its coast-down line. Saved with the run like the peaks.
    @Published private(set) var fields: [DynoField] = []
    @Published private(set) var coastNote: String?
    /// True once the page has worked out the run on it: `peaks` is then nil only when it found no full-throttle pull.
    @Published private(set) var worked = false
    /// The run on the page, by its folder name.
    @Published private(set) var runName: String?
    /// Bumped each time a run is opened, so the tab bar can switch to the Dyno tab.
    @Published private(set) var openCount = 0
    /// An image the page's Print button saved, for the share sheet.
    @Published var shared: Shared?
    @Published private(set) var loadError: String?

    private(set) lazy var webView: WKWebView = makeWebView()
    private var pageReady = false
    private var pending: (files: [String: String], car: [String: Double])?
    private var downloading: URL?
    private var runFolder: URL?
    private var saveTask: Task<Void, Never>?

    static var pageURL: URL? { Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Dyno") }

    /// Loads a saved run's log and track into the dyno, and with `show` asks for the Dyno tab. Without it the dyno works
    /// out the run in the background (right after a run is saved), so its peaks are there for Siri and the Runs tab.
    func open(_ session: StoredSession, show: Bool = true) {
        var run: [String: String] = [:]
        if let log = session.engineLog, let text = try? String(contentsOf: log, encoding: .utf8) {
            run["csv"] = text
            run["csvName"] = log.lastPathComponent
        }
        if let gpx = session.track, let text = try? String(contentsOf: gpx, encoding: .utf8) {
            run["gpx"] = text
            run["gpxName"] = gpx.lastPathComponent
        }
        // The run's fuel label (octane or blend), or none, so the last run's does not stay on the page.
        run["fuelGrade"] = session.summary?.fuelGrade ?? ""
        var car: [String: Double] = [:]
        if let name = session.summary.map({ Garage.current($0.vehicle) }) {
            // Today's garage preset for the car, with the weight and drag the run was recorded with on top.
            car = VehicleProfiles.profile(for: name)?.dynoFields ?? [:]
            car.merge(session.summary?.vehicleProfile?.dynoFields ?? [:]) { _, recorded in recorded }
        }
        // The run's fuel level as typed on the Record screen; the log's OBD-II Fuel Level column wins in the dyno.
        if let f = session.summary?.fuelPercent { car["fuel"] = f }
        guard run["csv"] != nil || run["gpx"] != nil else {
            loadError = "\(session.name) has no log or track to load."
            if show { openCount += 1 }
            return
        }
        loadError = nil
        runName = session.name
        runFolder = session.folder
        peaks = nil
        fields = []
        coastNote = nil
        worked = false
        pending = (run, car)
        if show { openCount += 1 }
        _ = webView
        send()
    }

    /// Shows a run on the Dyno tab: as it is, when it is the one already on the page (a result card's "Open chart"
    /// right after a run, so nothing typed there is lost), else loaded fresh.
    func show(_ session: StoredSession) {
        if runName == session.name && pending == nil && loadError == nil {
            openCount += 1
        } else {
            open(session)
        }
    }

    /// The car fields this run measured (coast-down) or that were typed in the dyno and differ from the car's details,
    /// and the car they would go to. Nil when there is nothing to save.
    var measuredForCar: (car: String, profile: VehicleProfile, changed: [DynoField])? {
        guard let folder = runFolder, !fields.isEmpty,
              let recorded = AppServices.shared.sessions.sessions.first(where: { $0.folder.lastPathComponent == folder.lastPathComponent })?
                  .summary?.vehicle, !recorded.isEmpty else { return nil }
        let car = Garage.current(recorded)   // the car's name today, if another app renamed it since
        let r = (VehicleProfiles.profile(for: car) ?? VehicleProfile()).updated(with: fields)
        return r.changed.isEmpty ? nil : (car, r.profile, r.changed)
    }

    /// Saves `measuredForCar` into the car's details (and, signed in, the shared garage) and says what it saved.
    func saveMeasuredToCar() -> String? {
        guard let m = measuredForCar else { return nil }
        VehicleProfiles.save(m.profile, for: m.car)
        GarageSyncer.shared.touched()
        objectWillChange.send()
        return "Saved " + m.changed.map { "\($0.name.lowercased()) \($0.valueText)" }.joined(separator: ", ") + " to " + m.car + "."
    }

    private func send() {
        guard pageReady, let p = pending else { return }
        pending = nil
        var run: [String: Any] = p.files
        run["app"] = true
        if !p.car.isEmpty { run["car"] = p.car }
        webView.callAsyncJavaScript("return typeof dynoRun === 'function' && dynoRun(run)", arguments: ["run": run],
                                    in: nil, in: .page) { [weak self] result in
            if case .success(let ok) = result, ok as? Bool == true { return }
            self?.loadError = "This copy of the dyno can't take a run from the app. Share the files from the Runs tab instead."
        }
    }

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakHandler(self), name: "dyno")
        // App mode: the page hides its banner, upload boxes, How It Works and footer, and skips its boot-in, from the
        // first paint. The website, opened anywhere else, never has this.
        config.userContentController.addUserScript(WKUserScript(source: "window.dynoAppMode = true;",
                                                                injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.websiteDataStore = .default()   // the page keeps its theme choice in localStorage
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.004, green: 0.02, blue: 0.012, alpha: 1)
        web.scrollView.backgroundColor = web.backgroundColor
        web.allowsBackForwardNavigationGestures = false
        if let url = Self.pageURL {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            loadError = "The dyno page is missing from this build."
        }
        return web
    }

    fileprivate func received(_ body: Any) {
        guard let m = body as? [String: Any] else { return }
        if let f = DynoField.list(fromMessage: m) {
            fields = f.fields
            coastNote = f.coast
            save()
            return
        }
        guard m["type"] as? String == "peaks" else { return }
        worked = true
        let num = { (k: String) -> Double? in (m[k] as? NSNumber)?.doubleValue }
        pullResults = SessionSummary.PullResult.list(fromMessage: m)
        guard let pulls = num("pulls"), pulls > 0, let hp = num("hp"), let wheel = num("whp") else {
            peaks = nil
            save()
            return
        }
        peaks = Peaks(pull: Int(num("pull") ?? 1), pulls: Int(pulls), axis: m["axis"] as? String ?? "RPM", hp: hp,
                      hpAt: num("hpAt") ?? 0, torque: num("tq"), torqueAt: num("tqAt"), wheelHP: wheel, boost: num("boost"))
        save()
    }

    /// Shows pull `n` (1-based) of the run on the page, as picking it in the page's pull list does.
    func showPull(_ n: Int) {
        guard pageReady else { return }
        webView.evaluateJavaScript("(()=>{const s=document.getElementById('pull');s.value=String(\(n - 1));s.dispatchEvent(new Event('change'))})()")
    }

    /// The share sheet's items for the shown chart: the share card image and a dyno.turboloser.co link that carries the
    /// chart itself. Nil when no pull is shown.
    func shareItems() async -> [Any]? {
        guard let peaks, pageReady else { return nil }
        let value = try? await webView.callAsyncJavaScript(
            "return {link: await dynoShareLink(name), curve: dynoCurve()}", arguments: ["name": runName ?? ""], contentWorld: .page)
        guard let m = value as? [String: Any], let curve = m["curve"] as? [String: Any], let rows = curve["c"] as? [[Any]] else { return nil }
        let d = { (x: Any) -> Double? in (x as? NSNumber)?.doubleValue }
        let points = rows.enumerated().compactMap { i, r -> ShareCard.Point? in
            guard r.count >= 4, let x = d(r[0]), let hp = d(r[1]), let w = d(r[3]) else { return nil }
            return ShareCard.Point(id: i, x: x, hp: hp, torque: d(r[2]), wheel: w)
        }
        let session = runFolder.flatMap { f in AppServices.shared.sessions.sessions.first { $0.folder.lastPathComponent == f.lastPathComponent } }
        let car = session?.summary?.vehicle ?? ""
        let card = ShareCard(car: car, date: session?.summary?.start, axis: curve["u"] as? String ?? "RPM", points: points,
                             peaks: peaks, photo: CarPhotos.image(for: Garage.current(car)))
        var items: [Any] = []
        if let image = card.image() { items.append(image) }
        if let link = (m["link"] as? String).flatMap(URL.init(string:)) { items.append(link) }
        return items.isEmpty ? nil : items
    }

    /// The shown pull as a Dragon Drive post: peaks, curve, chart link and the conditions line under the graph.
    func dragonDriveRun() async -> DragonDrive.Run? {
        guard let peaks, pageReady, let folder = runFolder else { return nil }
        let value = try? await webView.callAsyncJavaScript(
            "const c = dynoCurve(); return {link: await dynoShareLink(name), curve: c && c.c, k: (document.getElementById('cond') || {}).textContent || ''}",
            arguments: ["name": runName ?? ""], contentWorld: .page)
        guard let m = value as? [String: Any], let rows = m["curve"] as? [[Any]] else { return nil }
        let curve = rows.map { r in r.map { ($0 as? NSNumber)?.doubleValue } }
        let session = AppServices.shared.sessions.sessions.first { $0.folder.lastPathComponent == folder.lastPathComponent }
        let car = session?.summary?.vehicle ?? ""
        let start = session?.summary?.start ?? Date()
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        let title = (car.isEmpty ? "Dyno run" : car + " dyno run") + ", " + f.string(from: start)
        return DragonDrive.Run(id: folder.lastPathComponent, title: title, vehicle: car, start: start, peaks: peaks, curve: curve,
                               link: m["link"] as? String, conditions: m["k"] as? String)
    }

    /// Writes the peaks and fields into the run's session.json a second after the page stops changing them (a field being typed).
    private func save() {
        saveTask?.cancel()
        guard let folder = runFolder else { return }
        let value = peaks, list = fields.isEmpty ? nil : fields, coast = coastNote, each = pullResults.isEmpty ? nil : pullResults
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("session.json")),
                  var summary = try? dec.decode(SessionSummary.self, from: data),
                  summary.dyno != value || summary.dynoFields != list || summary.dynoCoast != coast || summary.pulls != each else { return }
            summary.pulls = each
            summary.dyno = value
            summary.dynoFields = list
            summary.dynoCoast = coast
            try? SessionFiles.writeSummary(summary, to: folder)
            AppServices.shared.sessions.reload()
        }
    }
}

/// The content controller keeps its handlers strongly; this breaks the loop back to the bridge.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var bridge: DynoBridge?
    init(_ bridge: DynoBridge) { self.bridge = bridge }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        MainActor.assumeIsolated { bridge?.received(body) }
    }
}

extension DynoBridge: WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageReady = true
        send()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        // Print saves its image with <a download>: that becomes a download, then the share sheet.
        if action.shouldPerformDownload { return (.download, preferences) }
        // Links out of the page (Open-Meteo, the support site) open in Safari; the page itself stays put.
        if let url = action.request.url, ["http", "https"].contains(url.scheme ?? "") {
            if action.navigationType == .linkActivated || action.targetFrame == nil { await UIApplication.shared.open(url) }
            return (.cancel, preferences)
        }
        return (.allow, preferences)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme ?? "") { UIApplication.shared.open(url) }
        return nil
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DynoPrints", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(suggestedFilename.isEmpty ? "VirtualDyno.jpg" : suggestedFilename)
        try? FileManager.default.removeItem(at: url)
        downloading = url
        return url
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let url = downloading { shared = Shared(url: url) }
        downloading = nil
    }
}
