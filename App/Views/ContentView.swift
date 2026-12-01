import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var dyno: DynoBridge
    @EnvironmentObject private var phoneGPS: PhoneGPS
    @AppStorage("offeredAlways") private var offeredAlways = false
    @State private var offerAlways = false
    enum Tab: String { case record, dyno, runs, devices, profile }
    @State private var tab: Tab = Demo.startTab.flatMap { Tab(rawValue: $0 == "about" ? "profile" : $0) } ?? .record

    var body: some View {
        TabView(selection: $tab) {
            RecordView()
                .tabItem { Label("Record", systemImage: "record.circle") }
                .tag(Tab.record)
            DynoView()
                .tabItem { Label("Dyno", systemImage: "gauge.with.needle") }
                .tag(Tab.dyno)
            SessionsView()
                .tabItem { Label("Runs", systemImage: "folder") }
                .tag(Tab.runs)
            DevicesView()
                .tabItem { Label("Devices", systemImage: "antenna.radiowaves.left.and.right") }
                .tag(Tab.devices)
            ProfileView()
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
                .tag(Tab.profile)
        }
        .tint(Phosphor.fg)
        .onChange(of: dyno.openCount) { tab = .dyno }
        // Once, after Location is allowed While Using: suggest Always, for Siri with the phone locked.
        .task(id: phoneGPS.authorization) {
            guard !offeredAlways, !Demo.isOn, phoneGPS.authorization == .authorizedWhenInUse else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            offerAlways = true
        }
        .alert("Use Siri with the phone locked?", isPresented: $offerAlways) {
            Button("Allow Always") { offeredAlways = true; phoneGPS.requestAlways() }
            Button("Not now", role: .cancel) { offeredAlways = true }
        } message: {
            Text("Say \"Start dyno\" and \"End dyno\" to run the logger hands-free. To start with the iPhone locked or the app "
                 + "closed, iOS needs Location set to Always. It's still used only while a run records. You can change this "
                 + "later on the Profile tab.")
        }
    }
}
