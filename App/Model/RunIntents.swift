import AppIntents
import CoreLocation
import Foundation
import TurboloserKit
import UIKit

// Siri and Shortcuts: "Start dyno" and "End dyno". "Dyno" is the app's Siri short name (INAlternativeAppNames in
// Info.plist), so every \(.applicationName) phrase works with "Dyno" as well as "Dyno Logger". Like Dragon Drive's
// DriveIntents.swift, they need no setup and no entitlement: App Shortcuts show up in Siri and Shortcuts once the app is
// installed. Keep "drive", "route" and "trip" out of the phrases: said while driving, Siri may hand those to Apple Maps.
// "Start a pull" and "End pull" (the owner's request, 2026-12-02) are the same start and end: one recording is one route,
// and the dyno finds the pulls inside it, so a "pull" phrase starts and stops the whole recording. iOS requires the app's
// name in every App Shortcut phrase, so they are said as "Start a Dyno pull" or "Dyno end pull"; the bare words work only
// as a personal shortcut named that way in the Shortcuts app. "Start Dyno logging" and "Stop Dyno logging" (same day) too.
//
// The recorder is native, so these run without opening the app (openAppWhenRun false), and on a locked phone with no Face
// ID (authenticationPolicy alwaysAllowed) when Settings, Siri, Allow Siri When Locked is on. A start uses the devices the
// app already knows: the remembered OBD-II adapter, GPS and GoPro reconnect on their own when they are in range, and Siri
// waits a few seconds for them. The one case that needs the app on screen: no Bluetooth GPS and location set to While
// Using, because iOS lets such an app start the iPhone's GPS only on screen. Then Siri asks to open the app.

/// Shared by Siri and the car screen (CarPlay.swift).
@MainActor
enum Hands {
    static var app: AppServices { AppServices.shared }

    /// Waits up to `seconds` for the remembered OBD-II adapter and GPS to come up (TurboloserKit's wait, shared with
    /// Dragon Drive). The GoPros are not waited for: they connect when the run starts, and one that is off starts
    /// recording when it is turned on. Returns what is connected, and how many GoPros will record.
    static func waitForDevices(seconds: Double) async -> (obd: Bool, gps: Bool, goPros: Int) {
        let ble = app.ble
        // Bluetooth's state is not known for a moment after a launch in the background.
        if ble.hasOBD || ble.hasGPS { _ = await ble.central.whenReady(timeout: 3) }
        // Hold the GPS link off screen too while Siri waits; the run keeps it (or StartRunIntent lets it go).
        ble.gps.runHold = true
        _ = await RunHelpers.wait(seconds: seconds) {
            (ble.obd.status == .streaming || !ble.hasOBD) && (ble.gps.connected || !ble.hasGPS)
        }
        return (ble.obd.status == .streaming, ble.gps.connected, ble.goPro.autoCameras.count)
    }

    /// Siri waited but did not start a run: let the GPS link go again.
    static func release() {
        if !app.recorder.isRecording { app.ble.gps.runHold = false }
    }

    static func setting(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

@available(iOS 17.0, *)
struct StartRunIntent: AppIntent, ForegroundContinuableIntent {
    static var title: LocalizedStringResource = "Start a run"
    static var description = IntentDescription("Starts recording a dyno run with your OBD-II adapter, GPS and GoPros, even with the phone locked.")
    static var openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = AppServices.shared
        if app.recorder.isRecording { return .result(dialog: "You're already recording a run. Say \"End dyno\" when you're done.") }
        let found = await Hands.waitForDevices(seconds: 8)
        // The start rule shared with Dragon Drive (TurboloserKit): a Bluetooth GPS needs no location permission; the
        // iPhone's GPS starts on screen with any permission, and with the phone locked only with Always.
        switch app.phoneGPS.startCheck(needsPhoneGPS: !found.gps) {
        case .ok:
            break
        case .denied:
            if !found.obd { Hands.release(); return .result(dialog: "Location is off for Dyno Logger and no Bluetooth GPS or OBD-II adapter is connected. Turn Location on in Settings, then try again.") }
        case .needsForeground:
            Hands.release()
            throw needsToContinueInForegroundError("I need to open Dyno Logger to start, because its location is set to While Using. Set it to Always on the Profile tab and I can start runs with the phone locked.") {
                StartRunIntent.go()
            }
        }
        StartRunIntent.go()
        // The per-device locked-start rule shared with Dragon Drive: say why a remembered device can't join.
        let ble = app.ble
        let off = DeviceStart.check(remembered: ble.hasOBD || ble.hasGPS, access: .current, power: ble.central.power) == .bluetoothOff
        return .result(dialog: IntentDialog(stringLiteral: (off ? "Bluetooth is off, so your adapter and GPS can't join. " : "")
                                                + StartRunIntent.spoken(found)))
    }

    @MainActor
    static func go() {
        let d = UserDefaults.standard
        AppServices.shared.recorder.start(vehicle: d.string(forKey: "vehicle") ?? "", useGoPro: Hands.setting("useGoPro"),
                                          fetchWeather: Hands.setting("fetchWeather"), guideCoasts: Hands.setting("guideCoasts"))
    }

    @MainActor
    static func spoken(_ f: (obd: Bool, gps: Bool, goPros: Int)) -> String {
        var parts: [String] = []
        if f.obd { parts.append("OBD-II") }
        parts.append(f.gps ? "your GPS" : "the iPhone's GPS")
        if f.goPros > 0 && Hands.setting("useGoPro") { parts.append(f.goPros == 1 ? "your GoPro" : RunHelpers.count(f.goPros, "GoPro", "GoPros")) }
        return "Recording your run with \(RunHelpers.spokenList(parts)). Say \"End dyno\" when you're done."
    }
}

@available(iOS 17.0, *)
struct EndRunIntent: AppIntent {
    static var title: LocalizedStringResource = "End the run"
    static var description = IntentDescription("Stops recording and saves the run, even with the phone locked.")
    static var openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let rec = AppServices.shared.recorder
        guard rec.isRecording else { return .result(dialog: "You're not recording a run.") }
        rec.stop()
        if let e = rec.error { return .result(dialog: IntentDialog(stringLiteral: e)) }
        // Saving waits a few seconds for the closing weather; Siri answers once it's written.
        let deadline = Date().addingTimeInterval(12)
        while rec.saving && Date() < deadline { try? await Task.sleep(nanoseconds: 250_000_000) }
        if let e = rec.error { return .result(dialog: IntentDialog(stringLiteral: e)) }
        // The dyno works the run out in the background; its peaks usually come within a couple of seconds.
        let dyno = AppServices.shared.dyno, until = Date().addingTimeInterval(5)
        while !dyno.worked && Date() < until { try? await Task.sleep(nanoseconds: 250_000_000) }
        if let p = dyno.peaks {
            let tq = p.torque.map { " and \(Int($0.rounded())) lb-ft" } ?? ""
            return .result(dialog: IntentDialog(stringLiteral: "Saved your run: about \(Int(p.hp.rounded())) horsepower\(tq). It's in the Dyno tab."))
        }
        if let r = rec.guide.lastResult { return .result(dialog: IntentDialog(stringLiteral: "Saved your run. " + r)) }
        return .result(dialog: "Saved your run. Open it in the Dyno tab to see the numbers.")
    }
}

/// Lets Siri's start put the run on the lock screen with the phone locked: iOS lets an app start a Live Activity from
/// the background only from an intent that says it does.
@available(iOS 17.0, *)
extension StartRunIntent: LiveActivityStartingIntent {}

@available(iOS 17.0, *)
struct RunShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartRunIntent(), phrases: [
            "Start \(.applicationName)",
            "\(.applicationName) start",
            "Start a run with \(.applicationName)",
            "Start a run in \(.applicationName)",
            "Start recording with \(.applicationName)",
            "Start logging with \(.applicationName)",
            "\(.applicationName) start a run",
            "\(.applicationName) start recording",
            "Begin \(.applicationName)",
            "\(.applicationName) go",
            "Start a pull with \(.applicationName)",
            "Start a pull in \(.applicationName)",
            "\(.applicationName) start a pull",
            "Start a \(.applicationName) pull",
            "Start \(.applicationName) logging",
            "\(.applicationName) start logging",
        ], shortTitle: "Start dyno", systemImageName: "record.circle")
        AppShortcut(intent: EndRunIntent(), phrases: [
            "End \(.applicationName)",
            "\(.applicationName) end",
            "Stop \(.applicationName)",
            "\(.applicationName) stop",
            "Finish \(.applicationName)",
            "\(.applicationName) finish",
            "\(.applicationName) I'm done",
            "\(.applicationName) done",
            "Done with \(.applicationName)",
            "\(.applicationName) stop recording",
            "End pull with \(.applicationName)",
            "End the pull in \(.applicationName)",
            "\(.applicationName) end pull",
            "End \(.applicationName) pull",
            "Stop logging with \(.applicationName)",
            "Stop \(.applicationName) logging",
            "\(.applicationName) stop logging",
        ], shortTitle: "End dyno", systemImageName: "stop.circle")
    }
}
