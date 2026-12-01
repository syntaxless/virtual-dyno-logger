import CoreLocation
import DynoLoggerCore
import Foundation
import TurboloserKit
import UIKit

/// The iPhone's own GPS. It is about 1 Hz, which is enough for the dyno's heading, road grade, altitude and weather
/// lookup, and is the track that gets saved when no external GPS is connected.
///
/// The location setup is TurboloserKit's RunLocation, the same as Dragon Drive's: on at launch so the fix is warm for
/// the first run (on screen only), and during a run (`beginRun`/`endRun`) kept on off screen with a
/// CLBackgroundActivitySession, so iOS is less likely to suspend or end the app mid-run.
@MainActor
final class PhoneGPS: NSObject, ObservableObject {
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var latest: TrackPoint?
    @Published private(set) var accuracy: Double?

    var onPoint: ((TrackPoint) -> Void)?
    let location = RunLocation()

    /// Whether a run that needs the iPhone's GPS can start from where the app is now (TurboloserKit's shared rule).
    func startCheck(needsPhoneGPS: Bool = true) -> LocationStart { location.startCheck(needsPhoneGPS: needsPhoneGPS) }

    override init() {
        super.init()
        authorization = location.manager.authorizationStatus
        // CoreLocation calls back on the main thread, where RunLocation was made.
        location.onAccess = { [weak self] _ in
            MainActor.assumeIsolated { self?.authorization = self?.location.manager.authorizationStatus ?? .notDetermined }
        }
        location.onLocations = { [weak self] locations in
            MainActor.assumeIsolated { self?.take(locations) }
        }
    }

    /// Location on, for the screen (the warm-up before a run).
    func start() { location.start() }

    /// A run started: keep the GPS on with the phone locked until `endRun`.
    func beginRun() { location.beginRun() }

    /// The run ended: back to on-screen only.
    func endRun() { location.endRun(keepUpdating: true) }

    /// Asks for Always, which Siri needs to start a run with the phone locked. iOS shows its prompt only once; after
    /// that the only way is the Settings app, which this opens instead.
    func requestAlways() {
        switch location.manager.authorizationStatus {
        case .notDetermined, .authorizedWhenInUse where !UserDefaults.standard.bool(forKey: "askedAlways"):
            UserDefaults.standard.set(true, forKey: "askedAlways")
            location.requestAlways { _ in }
        case .authorizedAlways:
            break
        default:
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }
    }

    func stop() { location.stop() }

    private func take(_ locations: [CLLocation]) {
        for l in locations where l.horizontalAccuracy >= 0 {
            let p = TrackPoint(
                time: l.timestamp,
                latitude: l.coordinate.latitude,
                longitude: l.coordinate.longitude,
                altitude: l.verticalAccuracy >= 0 ? l.altitude : nil,
                speed: l.speed >= 0 ? l.speed : nil,
                course: l.course >= 0 ? l.course : nil
            )
            latest = p
            accuracy = l.horizontalAccuracy
            onPoint?(p)
        }
    }
}
