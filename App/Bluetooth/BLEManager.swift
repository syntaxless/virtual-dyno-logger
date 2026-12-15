import CoreBluetooth
import DynoLoggerCore
import Foundation
import TurboloserKit

enum DeviceKind: String, CaseIterable, Codable {
    case obd = "OBD-II adapter"
    case raceBox = "RaceBox"
    case nmeaGPS = "GPS receiver"
    case goPro = "GoPro"
    case dragy = "Dragy"
    case obdeleven = "OBDeleven"
    case other = "Other"
}

struct DiscoveredDevice: Identifiable {
    let id: UUID
    let peripheral: CBPeripheral
    let name: String
    var kind: DeviceKind
    var rssi: Int
}

/// The app's devices, on TurboloserKit's Bluetooth code shared with Dragon Drive:
/// - one `BluetoothCentral` with a restore identifier, so iOS relaunches the app for a device mid-run and hands the
///   connections back, and remembered devices are connected by identifier with no scan;
/// - the GPS (`GPSLink`: a RaceBox or an NMEA receiver), held while the app is on screen and while a run records;
/// - the GoPros (`GoProFleet`: any number, connected when a run starts, restarted after a drop, stopped and optionally
///   put to sleep when it ends);
/// - the OBD-II adapter, the app's own (OBDLink), kept connected whenever it is in range.
/// This class scans for the Devices screen, sorts what it finds by kind and hands each device to the link that speaks
/// its protocol.
@MainActor
final class BLEManager: NSObject, ObservableObject, BluetoothCentralClient {
    @Published private(set) var state: BluetoothPower = .unknown
    @Published private(set) var devices: [UUID: DiscoveredDevice] = [:]
    @Published private(set) var scanning = false

    let central: BluetoothCentral
    let store: RememberedDevices
    let obd = OBDLink()
    let gps: GPSLink
    let goPro: GoProFleet

    private static let obdRole = "obd"

    override init() {
        let central = BluetoothCentral(restoreIdentifier: "com.itschefff.virtualdynologger.ble")
        let store = RememberedDevices(key: "logger.devices")
        self.central = central
        self.store = store
        gps = GPSLink(central: central, store: store)
        goPro = GoProFleet(central: central, store: store, keyPrefix: "logger.gopro")
        super.init()
        // Screenshot mode never touches Bluetooth (the Simulator has none, and it would ask for permission).
        guard !Demo.isOn else { return }
        Self.migrate(store)
        central.watch(self)
        central.discoverListeners["devices"] = { [weak self] p, name, services, rssi in
            MainActor.assumeIsolated { self?.discovered(p, name: name, services: services, rssi: rssi) }
        }
        if let o = store.devices(Self.obdRole).first { central.claim(o.id, by: self) }
        gps.screenHold = true
        goPro.boot()
        // Create the central at once when there is anything to reconnect: iOS may have relaunched the app for it.
        if !store.all.isEmpty { central.setUp() }
        gps.onChange = { [weak self] in MainActor.assumeIsolated { self?.objectWillChange.send() } }
    }

    /// 1.2 build 6 and earlier kept [id: kind] under "rememberedDevices".
    private static func migrate(_ store: RememberedDevices) {
        let d = UserDefaults.standard
        guard let old = d.dictionary(forKey: "rememberedDevices") as? [String: String] else { return }
        for (s, raw) in old {
            guard let id = UUID(uuidString: s), let kind = DeviceKind(rawValue: raw) else { continue }
            switch kind {
            case .obd, .other: store.remember(.init(id: id, role: obdRole, name: kind.rawValue), single: true)
            case .raceBox, .nmeaGPS:
                store.remember(.init(id: id, role: GPSLink.role, name: kind == .raceBox ? "RaceBox" : "GPS receiver",
                                     extra: ["kind": kind == .raceBox ? "raceBox" : "nmea"]), single: true)
            case .goPro: store.remember(.init(id: id, role: GoProFleet.role, name: "GoPro"), single: false)
            case .dragy, .obdeleven: break
            }
        }
        d.removeObject(forKey: "rememberedDevices")
    }

    func startScan() {
        guard state == .on else { return }
        scanning = true
        central.scan()
    }

    func stopScan() {
        scanning = false
        central.stopScan()
    }

    func connect(_ device: DiscoveredDevice, as kind: DeviceKind) {
        devices[device.id]?.kind = kind
        switch kind {
        case .obd, .other:
            if let old = store.devices(Self.obdRole).first, old.id != device.id {
                if let p = obd.peripheral { central.cancel(p) }
                central.release(old.id)
            }
            store.remember(.init(id: device.id, role: Self.obdRole, name: device.name), single: true)
            central.claim(device.id, by: self)
            central.connect(device.peripheral)
        case .raceBox, .nmeaGPS:
            gps.use(device.peripheral, name: device.name, kind: kind == .raceBox ? .raceBox : .nmea)
        case .goPro:
            goPro.pair(device.peripheral, name: device.name)
        case .dragy, .obdeleven:
            break
        }
        objectWillChange.send()
    }

    func disconnect(_ id: UUID) {
        if gps.remembered?.id == id { gps.forget() }
        else if goPro.cameras.contains(where: { $0.id == id }) { goPro.forget(id) }
        else if store.device(id)?.role == Self.obdRole {
            store.forget(id)
            if let p = obd.peripheral { central.cancel(p) }
            central.release(id)
            obd.detach()
        }
        objectWillChange.send()
    }

    func isConnected(_ id: UUID) -> Bool {
        if obd.peripheral?.identifier == id { return true }
        if gps.remembered?.id == id { return gps.connected }
        return goPro.cameras.contains { $0.id == id }
    }

    /// What Siri waits for before it starts a run: the remembered OBD-II adapter and GPS.
    var hasOBD: Bool { !store.devices(Self.obdRole).isEmpty }
    var hasGPS: Bool { gps.remembered != nil }

    private func reconnectOBD() {
        guard let o = store.devices(Self.obdRole).first, let p = central.peripheral(o.id) else { return }
        central.claim(o.id, by: self)
        central.connect(p)
    }

    private func discovered(_ p: CBPeripheral, name: String, services: [CBUUID], rssi: Int) {
        let kind = Self.classify(name: name, services: services)
        guard kind != nil || !name.isEmpty else { return }   // unnamed, unknown: not worth listing
        let id = p.identifier
        if devices[id] == nil {
            devices[id] = DiscoveredDevice(id: id, peripheral: p, name: name.isEmpty ? "Unnamed" : name,
                                           kind: kind ?? .other, rssi: rssi)
        } else {
            devices[id]?.rssi = rssi
        }
    }

    static func classify(name: String, services: [CBUUID]) -> DeviceKind? {
        let n = name.lowercased()
        let s = Set(services.map { $0.uuidString.uppercased() })
        if n.hasPrefix("racebox") { return .raceBox }
        if n.contains("dragy") { return .dragy }
        if n.hasPrefix("obdeleven") { return .obdeleven }   // before the "obd" match below: it is not an ELM327
        if s.contains(GoProBLE.service) || n.hasPrefix("gopro") { return .goPro }
        if !s.isDisjoint(with: OBDLink.knownServices) { return .obd }
        if ["obd", "elm", "vgate", "vlink", "v-link", "vlinker", "veepeak", "obdlink", "konnwei", "carista"]
            .contains(where: n.contains) { return .obd }
        if s.contains(GPSLink.uartService.uuidString.uppercased()) { return .nmeaGPS }
        return nil
    }

    // MARK: BluetoothCentralClient (the OBD-II adapter, and the central's state)

    nonisolated func centralDidUpdateState(_ c: BluetoothCentral) {
        MainActor.assumeIsolated {
            state = c.power
            if state == .on { reconnectOBD() } else { scanning = false }
        }
    }

    nonisolated func central(_ c: BluetoothCentral, didConnect p: CBPeripheral) {
        MainActor.assumeIsolated {
            if let old = obd.peripheral, old.identifier != p.identifier { c.cancel(old) }
            if devices[p.identifier] == nil {   // reconnected at launch: connected devices do not advertise
                devices[p.identifier] = DiscoveredDevice(id: p.identifier, peripheral: p,
                                                         name: p.name ?? "OBD-II adapter", kind: .obd, rssi: 0)
            }
            obd.attach(p)
            objectWillChange.send()
        }
    }

    nonisolated func central(_ c: BluetoothCentral, didFailToConnect p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { obd.failed(error) }
    }

    nonisolated func central(_ c: BluetoothCentral, didDisconnect p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            obd.detach()
            objectWillChange.send()
            // Dropped rather than disconnected on purpose: keep trying (a pending connect never times out).
            if store.device(p.identifier) != nil { c.connect(p) }
        }
    }

    nonisolated func central(_ c: BluetoothCentral, didRestore p: CBPeripheral) {
        MainActor.assumeIsolated {
            if p.state == .connected { obd.attach(p) } else { c.connect(p) }
        }
    }
}

extension TrackPoint {
    /// A fix from the Bluetooth GPS (RaceBox or NMEA).
    init(_ f: GPSFix) {
        self.init(time: f.time, latitude: f.latitude, longitude: f.longitude, altitude: f.altitude, speed: f.speed,
                  course: f.course, satellites: f.satellites, hdop: f.dop)
    }
}

extension GPSFix {
    init(_ p: TrackPoint) {
        self.init(time: p.time, latitude: p.latitude, longitude: p.longitude, altitude: p.altitude, speed: p.speed,
                  course: p.course, satellites: p.satellites, dop: p.hdop)
    }
}

extension GPSLink {
    /// The latest fix as the app's track point.
    var point: TrackPoint? { latest.map(TrackPoint.init) }
}
