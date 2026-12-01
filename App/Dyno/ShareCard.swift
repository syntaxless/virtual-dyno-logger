import Charts
import DynoLoggerCore
import SwiftUI

/// The share card: a 1080 x 1350 image of the dyno chart with the car's photo, name and peaks, like Dragon Drive's drive
/// card. It goes to the share sheet together with a dyno.turboloser.co link that carries the chart itself (no account,
/// nothing stored anywhere), so whoever gets it can open the chart in the dyno.
struct ShareCard: View {
    struct Point: Identifiable {
        let id: Int
        let x: Double
        let hp: Double
        let torque: Double?
        let wheel: Double
    }

    let car: String
    let date: Date?
    let axis: String
    let points: [Point]
    let peaks: SessionSummary.DynoPeaks
    let photo: UIImage?

    private let green = Phosphor.fg
    private let amber = Phosphor.amber
    private let cyan = Phosphor.cyan

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack {
                Text("trbo@losr: ~/dyno").foregroundStyle(Phosphor.ink)
                Spacer()
                Text("VIRTUAL DYNO").foregroundStyle(Phosphor.ink)
            }
            .font(.vt(38))
            .padding(.horizontal, 24)
            .padding(.vertical, 6)
            .background(green)

            HStack(alignment: .center, spacing: 28) {
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .frame(width: 300, height: 220).clipped()
                        .overlay(Rectangle().stroke(green, lineWidth: 3))
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(car.isEmpty ? "My car" : car).font(.vt(72)).foregroundStyle(Phosphor.hi).lineLimit(2).minimumScaleFactor(0.5)
                    if let date {
                        Text(date.formatted(date: .abbreviated, time: .omitted)).font(.vt(36)).foregroundStyle(Phosphor.mut)
                    }
                }
            }
            .padding(.horizontal, 40)

            HStack(spacing: 20) {
                tile("PEAK POWER", "\(Int(peaks.hp.rounded()))", "HP", green)
                tile("PEAK TORQUE", peaks.torque.map { "\(Int($0.rounded()))" } ?? "–", "LB-FT", amber)
                tile("WHEEL POWER", "\(Int(peaks.wheelHP.rounded()))", "WHP", cyan)
            }
            .padding(.horizontal, 40)

            Chart {
                ForEach(points) { p in
                    LineMark(x: .value(axis, p.x), y: .value("HP", p.hp), series: .value("Line", "HP"))
                        .foregroundStyle(green).lineStyle(StrokeStyle(lineWidth: 6))
                    if let t = p.torque {
                        LineMark(x: .value(axis, p.x), y: .value("lb-ft", t), series: .value("Line", "TQ"))
                            .foregroundStyle(amber).lineStyle(StrokeStyle(lineWidth: 6))
                    }
                    LineMark(x: .value(axis, p.x), y: .value("WHP", p.wheel), series: .value("Line", "WHP"))
                        .foregroundStyle(cyan).lineStyle(StrokeStyle(lineWidth: 5, dash: [18, 12]))
                }
            }
            .chartXAxis {
                AxisMarks { v in
                    AxisGridLine().foregroundStyle(green.opacity(0.25))
                    AxisValueLabel {
                        if let x = v.as(Double.self) {
                            Text(axis == "RPM" ? String(format: "%gK", x / 1000) : "\(Int(x))").font(.vt(30)).foregroundStyle(Phosphor.mut)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { v in
                    AxisGridLine().foregroundStyle(green.opacity(0.25))
                    AxisValueLabel { if let y = v.as(Double.self) { Text("\(Int(y))").font(.vt(30)).foregroundStyle(Phosphor.mut) } }
                }
            }
            .frame(height: 560)
            .padding(.horizontal, 40)

            HStack {
                Text(axis).foregroundStyle(Phosphor.mut)
                Spacer()
                Text("virtual dyno @ dyno.turboloser.co").foregroundStyle(Phosphor.mut)
            }
            .font(.vt(30))
            .padding(.horizontal, 40)
        }
        .padding(.bottom, 32)
        .frame(width: 1080, height: 1350, alignment: .top)
        .background(Phosphor.bg)
    }

    private func tile(_ title: String, _ value: String, _ unit: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.vt(28))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value).font(.vt(96)).monospacedDigit()
                Text(unit).font(.vt(32))
            }
        }
        .foregroundStyle(color)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(Rectangle().stroke(color, lineWidth: 2))
    }

    /// The card as a 1080 x 1350 image.
    @MainActor
    func image() -> UIImage? {
        let r = ImageRenderer(content: self)
        r.scale = 1
        return r.uiImage
    }
}
