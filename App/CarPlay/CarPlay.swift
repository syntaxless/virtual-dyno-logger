import CarPlay
import Combine
import DynoLoggerCore
import TurboloserKit
import UIKit

// The car screen, in Apple's Driving Task category (entitlement com.apple.developer.carplay-driving-task, granted to the
// developer account on 2026-11-21 for Dragon Drive). One list, like Dragon Drive's:
//   Run:   Start run, or End run with its time and what is recording (End asks to confirm)
//   GoPro: Pause filming / Resume filming during a run that records with the GoPros (they stay connected)
//   Last run: the newest run's car and dyno peaks, its distance and the timed runs found in it (0-60, 1/4 mile, 60-130)
// Start runs the same code as Siri's "Start dyno" (RunIntents.swift): it waits a few seconds for the remembered devices.
// Apple's rules for this category: system templates only (no chart on the car screen), at most two templates deep, and
// values on screen refreshed at most every 10 seconds, so the run's time moves in 10-second steps.
//
// The scene delegate is looked up by name from Info.plist (UIApplicationSceneManifest), so it stays @objc-named.

@objc(DLCarPlaySceneDelegate)
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var ic: CPInterfaceController?
    private var root: CPListTemplate?
    private var timer: Timer?
    private var watch: Set<AnyCancellable> = []
    private var starting = false

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        MainActor.assumeIsolated {
            ic = interfaceController
            let list = CPListTemplate(title: "Dyno Logger", sections: sections())
            root = list
            interfaceController.setRootTemplate(list, animated: false, completion: nil)
            let app = AppServices.shared
            app.recorder.objectWillChange.merge(with: app.ble.goPro.objectWillChange, app.sessions.objectWillChange, app.dyno.objectWillChange)
                .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
                .store(in: &watch)
            timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { if AppServices.shared.recorder.isRecording { self?.refresh() } }
            }
        }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        MainActor.assumeIsolated {
            timer?.invalidate()
            timer = nil
            watch = []
            ic = nil
            root = nil
        }
    }

    @MainActor
    private func refresh() {
        root?.updateSections(sections())
    }

    @MainActor
    private func sections() -> [CPListSection] {
        let app = AppServices.shared, rec = app.recorder
        var out: [CPListSection] = []

        let run: CPListItem
        if rec.isRecording {
            let secs = Int(Date().timeIntervalSince(rec.startedAt ?? Date()) / 10) * 10
            let miles = rec.distanceSoFar / 1609.344
            run = CPListItem(text: "End run", detailText: String(format: "%d:%02d", secs / 60, secs % 60)
                                 + (miles >= 0.05 ? String(format: " · %.1f mi", miles) : "") + " · " + sources())
            run.handler = { [weak self] _, done in
                MainActor.assumeIsolated { self?.confirmEnd() }
                done()
            }
        } else {
            run = CPListItem(text: starting ? "Starting..." : "Start run",
                             detailText: starting ? "Connecting your devices" : "Uses the devices in range, like \"Start dyno\"")
            run.handler = { [weak self] _, done in
                MainActor.assumeIsolated { self?.start() }
                done()
            }
        }
        run.accessoryType = .none
        out.append(CPListSection(items: [run], header: "Run", sectionIndexTitle: nil))

        let goPro = app.ble.goPro
        if goPro.runOn && rec.isRecording {
            let paused = goPro.paused
            let filming = goPro.autoCameras.filter { $0.state == .recording }.count
            let item = CPListItem(text: paused ? "Resume filming" : "Pause filming",
                                  detailText: paused ? "The GoPros stay connected" : "\(filming) of \(goPro.autoCameras.count) recording")
            item.handler = { _, done in
                MainActor.assumeIsolated { AppServices.shared.ble.goPro.setPaused(!paused) }
                done()
            }
            out.append(CPListSection(items: [item], header: "GoPro", sectionIndexTitle: nil))
        }

        if let last = app.sessions.sessions.first, let m = last.summary {
            // The drive's numbers too: distance and the timed runs found in it (the same as Dragon Drive's).
            let drive = m.drive.flatMap { d -> String? in
                guard d.distance >= 16 else { return nil }
                // Two timed runs at most: a longer line is cut off on the car screen.
                var s = d.distanceText
                if let t = d.zeroTo60 { s += String(format: " · 0-60 %.1f s", t) }
                if let t = d.quarter { s += String(format: " · 1/4 mi %.1f s", t) } else if let t = d.sixtyTo130 { s += String(format: " · 60-130 %.1f s", t) }
                return s
            }
            // With several pulls, the best one's peaks and how many pulls the run had.
            let best = m.pulls?.max { $0.hp < $1.hp }
            let peak = best.map { b in ": " + b.short + ((m.pulls?.count ?? 0) > 1 ? " (\(m.pulls!.count) pulls)" : "") } ?? m.dyno.map { ": " + $0.short }
            let item = CPListItem(text: (m.vehicle.isEmpty ? "Run" : m.vehicle) + (peak ?? ""),
                                  detailText: m.start.formatted(date: .abbreviated, time: .shortened)
                                      + (drive.map { " · " + $0 } ?? "")
                                      + (m.dyno == nil && drive == nil ? " · open it in the Dyno tab on the phone" : ""))
            out.append(CPListSection(items: [item], header: "Last run", sectionIndexTitle: nil))
        }
        return out
    }

    @MainActor
    private func sources() -> String {
        let ble = AppServices.shared.ble
        var parts: [String] = []
        if ble.obd.status == .streaming { parts.append("OBD-II") }
        parts.append(ble.gps.connected ? ble.gps.name : "iPhone GPS")
        if ble.goPro.recording { parts.append("GoPro") } else if ble.goPro.runOn && ble.goPro.paused { parts.append("GoPro paused") }
        return parts.joined(separator: " · ")
    }

    @MainActor
    private func start() {
        guard !starting, !AppServices.shared.recorder.isRecording else { return }
        starting = true
        refresh()
        Task { @MainActor in
            _ = await Hands.waitForDevices(seconds: 8)
            StartRunIntent.go()
            starting = false
            refresh()
        }
    }

    @MainActor
    private func confirmEnd() {
        let alert = CPAlertTemplate(titleVariants: ["End and save this run?"], actions: [
            CPAlertAction(title: "End run", style: .destructive) { [weak self] _ in
                MainActor.assumeIsolated {
                    AppServices.shared.recorder.stop()
                    self?.ic?.dismissTemplate(animated: true, completion: nil)
                }
            },
            CPAlertAction(title: "Keep recording", style: .cancel) { [weak self] _ in
                MainActor.assumeIsolated { self?.ic?.dismissTemplate(animated: true, completion: nil) }
            },
        ])
        ic?.presentTemplate(alert, animated: true, completion: nil)
    }
}
