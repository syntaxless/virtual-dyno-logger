import SwiftUI

@main
struct DynoLoggerApp: App {
    @StateObject private var ble: BLEManager
    @StateObject private var phoneGPS: PhoneGPS
    @StateObject private var sessions: SessionStore
    @StateObject private var recorder: Recorder
    @StateObject private var dyno: DynoBridge
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let app = AppServices.shared
        _ble = StateObject(wrappedValue: app.ble)
        _phoneGPS = StateObject(wrappedValue: app.phoneGPS)
        _sessions = StateObject(wrappedValue: app.sessions)
        _recorder = StateObject(wrappedValue: app.recorder)
        _dyno = StateObject(wrappedValue: app.dyno)
        Appearance.apply()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(ble)
                .environmentObject(ble.obd)
                .environmentObject(ble.gps)
                .environmentObject(ble.goPro)
                .environmentObject(phoneGPS)
                .environmentObject(sessions)
                .environmentObject(recorder)
                .environmentObject(dyno)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { if scenePhase == .active { GarageSyncer.shared.syncSoon(after: 1) } }
    }
}

/// The app's one set of devices, recorder and runs. Siri's intents (RunIntents.swift) run in the app's process, with or
/// without the app on screen, and reach the same recorder through it; the first of the two to ask creates it.
@MainActor
final class AppServices {
    static let shared = AppServices()

    let ble = BLEManager()
    let phoneGPS = PhoneGPS()
    let sessions = SessionStore()
    let recorder: Recorder
    let dyno = DynoBridge()

    private init() {
        recorder = Recorder(ble: ble, phoneGPS: phoneGPS, sessions: sessions)
        Demo.start(ble: ble, recorder: recorder, sessions: sessions, dyno: dyno)
    }
}
