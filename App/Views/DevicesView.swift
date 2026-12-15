import CoreBluetooth
import SwiftUI
import TurboloserKit

struct DevicesView: View {
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var goPro: GoProFleet

    /// What one row shows; in screenshot mode (Demo) the rows are made up, because the Simulator has no Bluetooth.
    private struct Row: Identifiable {
        let id: String
        let name: String
        let kind: DeviceKind
        let rssi: Int
        let connected: Bool
        let device: DiscoveredDevice?
    }

    private var rows: [Row] {
        if Demo.isOn {
            return Demo.devices.map { Row(id: $0.name, name: $0.name, kind: $0.kind, rssi: $0.rssi, connected: $0.connected, device: nil) }
        }
        return ble.devices.values.map { Row(id: $0.id.uuidString, name: $0.name, kind: $0.kind, rssi: $0.rssi, connected: ble.isConnected($0.id), device: $0) }
    }

    private var bluetoothOn: Bool { Demo.isOn || ble.state == .on }

    var body: some View {
        TerminalScreen(path: "logger/devices", status: ble.scanning || Demo.isOn ? "scanning" : nil) {
            if !bluetoothOn {
                PromptLine(text: ble.state == .unauthorized
                           ? "Dyno Logger isn't allowed to use Bluetooth. Turn it on in Settings > Dyno Logger."
                           : "Turn on Bluetooth to find your OBD-II adapter, GPS and GoPro.", color: Phosphor.amber)
                if ble.state == .unauthorized, let url = URL(string: UIApplication.openSettingsURLString) {
                    Link(destination: url) { Text("Open Settings") }.buttonStyle(BracketButtonStyle())
                }
            } else {
                Button(ble.scanning ? "Stop scan" : "Scan again") { ble.scanning ? ble.stopScan() : ble.startScan() }
                    .buttonStyle(BracketButtonStyle())
                    .disabled(Demo.isOn)
            }

            let all = rows
            if bluetoothOn && all.isEmpty {
                PromptLine(text: "Looking for devices. Turn on the adapter (start the car), the RaceBox and the GoPro.")
            }
            if !goPro.cameras.isEmpty { goProPanel }
            if !goPro.pairNote.isEmpty { PromptLine(text: goPro.pairNote, color: Phosphor.amber) }
            ForEach(DeviceKind.allCases, id: \.self) { kind in
                let paired = Set(goPro.cameras.map(\.id.uuidString))
                let list = all.filter { $0.kind == kind && !(kind == .goPro && paired.contains($0.id)) }
                    .sorted { $0.rssi > $1.rssi }
                if !list.isEmpty {
                    Panel(title: kind.rawValue) {
                        ForEach(list) { deviceRow($0) }
                        if let f = footer(kind) { Text(f).font(.vtCaption).foregroundStyle(Phosphor.mut) }
                    }
                }
            }
        }
        .onAppear { ble.startScan() }
        .onDisappear { ble.stopScan() }
    }

    /// The paired GoPros (any number). They connect when a run starts, so between runs they show as paired, not connected.
    private var goProPanel: some View {
        Panel(title: "Your GoPros") {
            ForEach(goPro.cameras, id: \.id) { c in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(c.label).foregroundStyle(Phosphor.hi)
                        Spacer()
                        Text(camState(c)).font(.vtSmall).foregroundStyle(c.state == .recording ? Phosphor.err : c.state == .error ? Phosphor.amber : Phosphor.mut)
                    }
                    if !c.note.isEmpty { Text(c.note).font(.vtCaption).foregroundStyle(Phosphor.mut) }
                    HStack(spacing: 12) {
                        Toggle("Record with runs", isOn: Binding(get: { c.auto }, set: { goPro.setAuto(c.id, $0) }))
                            .toggleStyle(BracketToggleStyle())
                        Spacer()
                        Button("Test") { goPro.check(c.id, test: true) }.buttonStyle(BracketButtonStyle())
                            .disabled(Demo.isOn || goPro.runOn)
                        Button("Forget") { goPro.forget(c.id) }.buttonStyle(BracketButtonStyle(color: Phosphor.mut))
                            .disabled(Demo.isOn || goPro.runOn)
                    }
                }
                .font(.vtBody)
            }
            Toggle("Turn the GoPros off after a run", isOn: Binding(get: { goPro.sleepAfter }, set: { goPro.sleepAfter = $0 }))
                .toggleStyle(BracketToggleStyle())
            Text("They connect when a run starts, even with the phone locked, start recording, and start again if one drops out. "
                 + "Test records about 5 seconds.")
                .font(.vtCaption).foregroundStyle(Phosphor.mut)
        }
    }

    private func camState(_ c: GoProCamera) -> String {
        var s: String
        switch c.state {
        case .idle: s = "Paired"
        case .connecting: s = "Connecting"
        case .connected: s = "Connected"
        case .recording: s = "Recording"
        case .paused: s = "Paused"
        case .stopping: s = "Stopping"
        case .error: s = "Problem"
        }
        if let b = c.battery { s += ", \(b)%" }
        return s
    }

    @ViewBuilder
    private func deviceRow(_ d: Row) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                Text(d.name).foregroundStyle(Phosphor.hi)
                Text(d.connected ? "Connected" : "Signal \(d.rssi) dBm")
                    .font(.vtSmall).foregroundStyle(d.connected ? Phosphor.fg : Phosphor.mut)
            }
            Spacer()
            switch d.kind {
            case .dragy, .obdeleven:
                Text("Not supported").font(.vtSmall).foregroundStyle(Phosphor.dim)
            case .other:
                Menu {
                    Button("OBD-II adapter") { if let dev = d.device { ble.connect(dev, as: .obd) } }
                    Button("NMEA GPS receiver") { if let dev = d.device { ble.connect(dev, as: .nmeaGPS) } }
                } label: {
                    Text("[ Use as ]").font(.vtBody).foregroundStyle(Phosphor.fg)
                }
            default:
                Button(d.connected ? "Disconnect" : d.kind == .goPro ? "Pair" : "Connect") {
                    guard let dev = d.device else { return }
                    d.connected ? ble.disconnect(dev.id) : ble.connect(dev, as: dev.kind)
                }
                .buttonStyle(BracketButtonStyle(color: d.connected ? Phosphor.mut : Phosphor.fg))
            }
        }
        .font(.vtBody)
    }

    private func footer(_ kind: DeviceKind) -> String? {
        switch kind {
        case .dragy:
            return "Dragy's Bluetooth protocol is not public, so this app cannot read it. Export the run from the Dragy app "
                + "and load that CSV into the Virtual Dyno's GPS box."
        case .obdeleven:
            return "OBDeleven uses its own Bluetooth protocol, not the standard OBD-II (ELM327) one, so this app cannot read it. "
                + "Use a generic Bluetooth LE ELM327 adapter instead, such as the VEEPEAK OBDCheck BLE."
        case .goPro:
            return "The first time, put the camera in pairing mode: Preferences > Wireless Connections > Connect Device > GoPro Quik."
        case .other:
            return "Devices that don't say what they are. Many cheap OBD-II adapters show up here."
        default:
            return nil
        }
    }
}
