import ActivityKit
import AppIntents
import Foundation

// A run on the lock screen and in the Dynamic Island (a Live Activity), like Dragon Drive's drive. This file is in both
// targets: the app (LiveRun starts, updates and ends the activity as the recorder changes) and the RunWidget extension
// (draws it). Waking a locked phone shows the run's time, what is recording and the guided run's next step, with an
// End button and no unlock.

struct RunActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "OBD-II · RaceBox · GoPro"
        var sources: String
        /// The guided run's next step, such as "Pull: floor it in one gear".
        var step: String
    }
    var vehicle: String
    var start: Date
}

/// The lock screen's End button. iOS runs a LiveActivityIntent in the app's process, even with the phone locked; it
/// reaches the recorder through a notification, because the widget extension compiles this file too.
struct EndRunFromLockScreenIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "End the run"
    static var description = IntentDescription("Stops recording and saves the run.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            NotificationCenter.default.post(name: RunActivityAttributes.endCommand, object: nil)
        }
        return .result()
    }
}

extension RunActivityAttributes {
    static let endCommand = Notification.Name("DynoLoggerEndRun")
}

#if !WIDGET_EXTENSION
import TurboloserKit

/// App side: one activity at a time, following the recorder. The rules (update only on a change and at most every
/// 10 s, leave it once swiped away, end strays from an earlier launch) are TurboloserKit's, shared with Dragon Drive.
/// From the background it starts only inside Siri's start (a LiveActivityStartingIntent); otherwise the next call, at
/// the latest when the app is on screen, tries again.
@MainActor
final class LiveRun {
    static let shared = LiveRun()
    private let controller = LiveActivityController<RunActivityAttributes>(minInterval: 10)

    func sync(on: Bool, vehicle: String, start: Date, state: RunActivityAttributes.ContentState) {
        controller.sync(on: on, attributes: RunActivityAttributes(vehicle: vehicle, start: start), state: state)
    }
}
#endif
