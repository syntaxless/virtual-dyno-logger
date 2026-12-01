import SwiftUI

@main
struct DynoLoggerApp: App {
    @StateObject private var ble: BLEManager
    @StateObject private var phoneGPS: PhoneGPS
    @StateObject private var sessions: SessionStore
    @StateObject private var recorder: Recorder
    @StateObject private var dyno = DynoBridge()

    init() {
        let ble = BLEManager()
        let phoneGPS = PhoneGPS()
        let sessions = SessionStore()
        _ble = StateObject(wrappedValue: ble)
        _phoneGPS = StateObject(wrappedValue: phoneGPS)
        _sessions = StateObject(wrappedValue: sessions)
        let recorder = Recorder(ble: ble, phoneGPS: phoneGPS, sessions: sessions)
        _recorder = StateObject(wrappedValue: recorder)
        Appearance.apply()
        Demo.start(ble: ble, recorder: recorder, sessions: sessions)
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
    }
}
