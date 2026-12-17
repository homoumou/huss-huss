import Charts
import SwiftUI

/// Hand speed of the last 50 watch swings, with the 10-swing average, at the
/// top of the Swings list.
struct HandSpeedTrend: View {
    let log: HandSpeedLog
    let language: CoachLanguage

    /// Colors checked for colour-blind separation and contrast on the dark
    /// list row (dataviz validator, dark mode).
    static let swingColor = Color(hex: 0x3B9AD0)
    static let averageColor = Color(hex: 0xC2931A)
    static let shown = 50
    static let window = 10

    @State private var selected: Int?

    private var L: Loc { Loc(lang: language) }

    private struct Point: Identifiable {
        var number: Int
        var date: Date
        var speed: Double
        var average: Double
        var id: Int { number }
    }

    private var points: [Point] {
        let all = log.entries
        let averages = HandSpeedLog.movingAverage(all.map(\.speed), window: Self.window)
        let first = max(0, all.count - Self.shown)
        return (first..<all.count).map {
            Point(number: $0 + 1, date: all[$0].date, speed: SpeedUnit.value(all[$0].speed, language),
                  average: SpeedUnit.value(averages[$0], language))
        }
    }

    var body: some View {
        let points = points
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("Hand speed", "手速")).font(.headline)
                Text(SpeedUnit.name(language)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                legend
            }
            if let last = points.last {
                HStack(spacing: 0) {
                    tile(L("Last", "最近一杆"), last.speed)
                    tile(L("10-swing average", "10 杆平均"), last.average)
                    tile(L("Fastest", "最快"), points.map(\.speed).max() ?? last.speed)
                }
            }
            if points.count >= 2 {
                details(selected.flatMap { n in points.first { $0.number == n } })
                chart(points)
            } else {
                Text(L("The trend appears after a few swings with the watch.", "用手表挥几杆后这里会显示趋势。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }

    private var legend: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Circle().fill(Self.swingColor).frame(width: 8, height: 8)
                Text(L("Swing", "每杆"))
            }
            HStack(spacing: 5) {
                Capsule().fill(Self.averageColor).frame(width: 14, height: 2)
                Text(L("10-swing avg", "10 杆平均"))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func tile(_ label: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(String(format: "%.0f", value))
                .font(.title2.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ChartContentBuilder
    private func swingMarks(_ points: [Point]) -> some ChartContent {
        ForEach(points) { p in
            PointMark(x: .value("Swing", p.number), y: .value("Speed", p.speed))
                .symbol { SwingDot() }
                .accessibilityLabel(L("Swing \(p.number)", "第 \(p.number) 杆"))
                .accessibilityValue(String(format: "%.0f %@", p.speed, SpeedUnit.name(language)))
        }
    }

    @ChartContentBuilder
    private func averageLine(_ points: [Point]) -> some ChartContent {
        ForEach(points) { p in
            LineMark(x: .value("Swing", p.number), y: .value("Average", p.average))
                .foregroundStyle(Self.averageColor)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
        }
    }

    @ChartContentBuilder
    private func selection(_ current: Point?) -> some ChartContent {
        if let current {
            RuleMark(x: .value("Swing", current.number))
                .foregroundStyle(Color.white.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
    }

    private func chart(_ points: [Point]) -> some View {
        let speeds = points.map(\.speed) + points.map(\.average)
        let low: Double = speeds.min() ?? 0
        let high: Double = speeds.max() ?? 1
        let pad: Double = max(2, (high - low) * 0.15)
        let xLow = Double(points.first!.number) - 0.5
        let xHigh = Double(points.last!.number) + 0.5
        let current: Point? = selected.flatMap { n in points.first { $0.number == n } }
        let chart = Chart {
            averageLine(points)
            swingMarks(points)
            selection(current)
        }
        return chart
            .chartYScale(domain: (low - pad)...(high + pad))
            .chartXScale(domain: xLow...xHigh)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisValueLabel().foregroundStyle(Color.secondary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.white.opacity(0.1))
                    AxisValueLabel().foregroundStyle(Color.secondary)
                }
            }
            .chartOverlay { proxy in
                // Tap a swing to see it; tap it again (or away) to hide.
                // (A drag selection would fight the list's scrolling.)
                GeometryReader { geo in
                    Rectangle().fill(Color.clear).contentShape(Rectangle())
                        .onTapGesture { location in
                            guard let plot = proxy.plotFrame else { return }
                            let x = location.x - geo[plot].origin.x
                            guard let value: Double = proxy.value(atX: x) else { return }
                            let n = Int(value.rounded())
                            let hit = points.contains { $0.number == n }
                            selected = (!hit || selected == n) ? nil : n
                        }
                }
            }
            .frame(height: 180)
    }

    /// The tapped swing, in one line above the chart (a fixed line, so the chart never moves).
    private func details(_ p: Point?) -> some View {
        HStack(spacing: 6) {
            if let p {
                Text(L("Swing \(p.number)", "第 \(p.number) 杆")).fontWeight(.semibold)
                Text(p.date, format: .dateTime.day().month().hour().minute()).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Circle().fill(Self.swingColor).frame(width: 6, height: 6)
                Text(String(format: "%.0f", p.speed)).fontWeight(.semibold).monospacedDigit()
                Capsule().fill(Self.averageColor).frame(width: 10, height: 2)
                Text(String(format: L("avg %.0f", "平均 %.0f"), p.average)).monospacedDigit()
            } else {
                Text(L("Tap a swing for its details.", "轻点一个点看这一杆。")).foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .frame(height: 18)
    }
}

/// One swing on the trend: a dot with a ring in the card colour, so it stays
/// clear where it crosses the average line.
private struct SwingDot: View {
    var body: some View {
        Circle()
            .fill(HandSpeedTrend.swingColor)
            .frame(width: 8, height: 8)
            .overlay(Circle().stroke(Color(uiColor: .secondarySystemGroupedBackground), lineWidth: 2).frame(width: 12, height: 12))
    }
}
