import DynoLoggerCore
import SwiftUI

/// The run's result, shown on the Record screen as soon as a run stops: the dyno works the run out in the background
/// (DynoBridge.open(show: false) right after saving), and this shows its peaks, how many pulls it found and what was
/// measured, with one tap to the chart and one to keep a coast-down's numbers in the car's details.
struct DynoResultCard: View {
    @EnvironmentObject private var dyno: DynoBridge
    let run: StoredSession
    @State private var saved: String?

    /// The dyno's answer for this run: live from the page while it is the run on it, else as saved with the run.
    private var live: Bool { dyno.runName == run.name }
    private var peaks: SessionSummary.DynoPeaks? { live ? dyno.peaks : run.summary?.dyno }
    private var fields: [DynoField] { live ? dyno.fields : run.summary?.dynoFields ?? [] }
    private var coast: String? { live ? dyno.coastNote : run.summary?.dynoCoast }
    private var each: [SessionSummary.PullResult] { live ? dyno.pullResults : run.summary?.pulls ?? [] }
    /// Tapping a pull shows it on the page, only while this run is the one on it.
    private var pickPull: (@MainActor (Int) -> Void)? {
        guard live else { return nil }
        let d = dyno
        return { d.showPull($0) }
    }
    private var working: Bool { live ? !dyno.worked && dyno.loadError == nil : run.summary?.dyno == nil && run.summary?.dynoFields == nil }

    var body: some View {
        Panel(title: "Dyno Result", color: Phosphor.fg) {
            if let p = peaks {
                HStack(spacing: 10) {
                    StatTile(title: "Power", value: "\(Int(p.hp.rounded()))", unit: "HP", color: Phosphor.fg, size: 44)
                    StatTile(title: "Torque", value: p.torque.map { "\(Int($0.rounded()))" }, unit: "LB-FT", color: Phosphor.amber, size: 44)
                }
                HStack(spacing: 10) {
                    StatTile(title: "Wheel", value: "\(Int(p.wheelHP.rounded()))", unit: "WHP", color: Phosphor.cyan, size: 44)
                    StatTile(title: "Boost", value: p.boost.map { String(format: "%.1f", $0) } ?? "N/A", unit: "PSI", color: Phosphor.pink, size: 44)
                }
                PromptLine(text: pullText(p), color: Phosphor.amber)
                if each.count > 1 { PullList(pulls: each, axis: p.axis, shown: p.pull, pick: pickPull) }
            } else if working {
                PromptLine(text: "The dyno is working out the run...", color: Phosphor.amber)
            } else if let e = live ? dyno.loadError : nil {
                PromptLine(text: e, color: Phosphor.err)
            } else {
                PromptLine(text: "No full-throttle pull found. Floor it in one gear from about 2,500 RPM to redline, "
                           + "on a flat, straight road.", color: Phosphor.err)
            }
            if let d = run.summary?.drive, d.distance >= 16 {
                PromptLine(text: d.distanceText + (d.runsText.isEmpty ? "" : " · " + d.runsText), color: Phosphor.cyan)
            }
            if !fields.isEmpty { DynoFieldList(fields: fields) }
            if let c = coast { PromptLine(text: c, color: Phosphor.amber) }
            HStack(spacing: 12) {
                Button("Open chart") { dyno.show(run) }.buttonStyle(BracketButtonStyle())
                if live, let m = dyno.measuredForCar {
                    Button("Save to \(m.car)") { saved = dyno.saveMeasuredToCar() }.buttonStyle(BracketButtonStyle())
                }
                Spacer(minLength: 0)
            }
            if let saved { PromptLine(text: saved, color: Phosphor.fg) }
        }
        .onChange(of: run.name) { saved = nil }
    }

    private func pullText(_ p: SessionSummary.DynoPeaks) -> String {
        let at = p.axis == "MPH" ? "\(Int(p.hpAt.rounded())) MPH" : (Int((p.hpAt / 10).rounded()) * 10).formatted() + " RPM"
        return (p.pulls > 1 ? "Pull \(p.pull) of \(p.pulls)" : "1 pull") + ", peak power at " + at + "."
    }
}

/// Every pull the dyno found in a run, each with its own result: the run is one recording, like a Dragon Drive drive, and
/// every full-throttle pull in it is measured. With `pick`, tapping a pull shows it in the Dyno tab.
struct PullList: View {
    let pulls: [SessionSummary.PullResult]
    let axis: String
    var shown: Int?
    var pick: (@MainActor (Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(pulls) { p in
                Button { pick?(p.pull) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(p.pull == shown ? "[ >> ]" : "[ \(p.pull) ]").foregroundStyle(p.pull == shown ? Phosphor.fg : Phosphor.dim)
                            Text("Pull \(p.pull)").foregroundStyle(Phosphor.hi)
                            Spacer(minLength: 4)
                            Text(p.short).foregroundStyle(Phosphor.amber).monospacedDigit()
                        }
                        .font(.vtBody)
                        Text(p.range(axis: axis)).font(.vtSmall).foregroundStyle(Phosphor.mut)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(pick == nil)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Where each of the dyno's numbers came from for a run: measured ones with their source, then the car's details and
/// typed values, then the fields still on the dyno's defaults in one line.
struct DynoFieldList: View {
    let fields: [DynoField]

    var body: some View {
        let shown = fields.filter { !$0.source.isEmpty }.sorted { rank($0) < rank($1) }
        let defaults = fields.filter { $0.source.isEmpty }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(shown) { f in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(f.measured ? "[ OK ]" : "[ -- ]").foregroundStyle(f.measured ? Phosphor.fg : Phosphor.dim)
                    Text(f.name).foregroundStyle(Phosphor.hi).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Text(f.valueText).foregroundStyle(f.measured ? Phosphor.amber : Phosphor.mut).monospacedDigit()
                    Text(f.sourceName).foregroundStyle(Phosphor.mut).font(.vtSmall).frame(width: 82, alignment: .trailing)
                }
                .font(.vtBody)
                .accessibilityElement(children: .combine)
            }
            if !defaults.isEmpty {
                Text("Defaults: " + defaults.map(\.name).joined(separator: ", ") + ". Type them in the dyno if you know them.")
                    .font(.vtCaption).foregroundStyle(Phosphor.dim)
            }
        }
    }

    private func rank(_ f: DynoField) -> Int {
        ["coast": 0, "log": 1, "gps": 2, "weather": 3, "car": 4, "typed": 5][f.source] ?? 6
    }
}
