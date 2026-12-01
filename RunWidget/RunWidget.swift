import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// Draws the run's Live Activity (App/Shared/RunActivity.swift, shared with the app): lock screen, Dynamic Island, StandBy,
// in the app's green phosphor colors.

@main
struct RunWidgetBundle: WidgetBundle {
    var body: some Widget { RunLiveActivity() }
}

private let green = Color(red: 0.275, green: 0.941, blue: 0.541)
private let dim = Color(red: 0.275, green: 0.941, blue: 0.541).opacity(0.65)
private let rec = Color(red: 1.0, green: 0.42, blue: 0.37)

struct RunLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunActivityAttributes.self) { ctx in
            LockScreenRun(ctx: ctx)
                .activityBackgroundTint(Color(red: 0.004, green: 0.03, blue: 0.015).opacity(0.92))
                .activitySystemActionForegroundColor(green)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("REC", systemImage: "record.circle").foregroundColor(rec).font(.caption.monospaced())
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: ctx.attributes.start...Date.distantFuture, countsDown: false)
                        .font(.headline.monospacedDigit()).foregroundColor(green).frame(maxWidth: 70)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(ctx.state.step).font(.subheadline.monospaced()).foregroundColor(green).lineLimit(2)
                }
                DynamicIslandExpandedRegion(.bottom) { EndButton() }
            } compactLeading: {
                Image(systemName: "record.circle").foregroundColor(rec)
            } compactTrailing: {
                Text(timerInterval: ctx.attributes.start...Date.distantFuture, countsDown: false)
                    .monospacedDigit().foregroundColor(green).frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "record.circle").foregroundColor(rec)
            }
        }
    }
}

struct LockScreenRun: View {
    let ctx: ActivityViewContext<RunActivityAttributes>
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("● REC  " + (ctx.attributes.vehicle.isEmpty ? "Dyno Logger" : ctx.attributes.vehicle))
                    .font(.caption.monospaced()).foregroundColor(rec)
                Text(timerInterval: ctx.attributes.start...Date.distantFuture, countsDown: false)
                    .font(.system(size: 32, weight: .semibold, design: .monospaced)).monospacedDigit().foregroundColor(green)
                Text(ctx.state.step).font(.subheadline.monospaced()).foregroundColor(green).lineLimit(2)
                Text(ctx.state.sources).font(.caption.monospaced()).foregroundColor(dim).lineLimit(1)
            }
            Spacer(minLength: 0)
            EndButton()
        }
        .padding(16)
    }
}

struct EndButton: View {
    var body: some View {
        Button(intent: EndRunFromLockScreenIntent()) {
            Text("End").font(.headline.monospaced()).padding(.horizontal, 6)
        }
        .tint(green)
        .foregroundColor(.black)
        .buttonStyle(.borderedProminent)
    }
}
