import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var dyno: DynoBridge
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
    }
}
