import SwiftUI

extension SwingMetric {
    func name(_ lang: CoachLanguage) -> String {
        let L = Loc(lang: lang)
        switch self {
        case .gripKnee: return L("Grip–knee gap", "握把–膝盖距离")
        case .torsoLean: return L("Torso lean", "上身前倾")
        case .headHeight: return L("Head height", "头的高度")
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .gripKnee, .headHeight: return String(format: "%+.0f%%", value * 100)
        case .torsoLean: return String(format: "%.0f°", value)
        }
    }

    var color: Color {
        switch self {
        case .gripKnee: return .orange
        case .torsoLean: return .mint
        case .headHeight: return .pink
        }
    }
}

/// One small chart per metric over the swing, sharing a time axis, with the
/// playhead. Drag on a chart to scrub.
struct MetricStrip: View {
    @ObservedObject var model: ReplayModel
    let analysis: SwingAnalysis
    let language: CoachLanguage
    private var L: Loc { Loc(lang: language) }

    private var domain: ClosedRange<Double> {
        let from = analysis.startTime - 0.2, to = analysis.endTime + 0.3
        return from...max(to, from + 0.1)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if model.curves.isEmpty {
                    Text(L("Not enough body points in this swing to draw the curves.",
                           "这一杆的身体关键点太少，画不出曲线。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.curves, id: \.metric) { curve in
                    row(curve)
                }
                Text(L("Change from setup. Grip–knee gap: room between the hands and the \(analysis.handedness == .right ? "right" : "left") knee (down the line only). Head height: % of body height, + is up.",
                       "都是和准备时比。握把–膝盖距离：手和\(analysis.handedness == .right ? "右" : "左")膝之间的空间（只在身后视角）。头的高度：占身高的百分比，正数是抬高。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal)
        }
    }

    private func row(_ curve: MetricCurve) -> some View {
        let now = curve.value(at: model.currentTime)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Circle().fill(curve.metric.color).frame(width: 7, height: 7)
                    Text(curve.metric.name(language))
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Text(now.map(curve.metric.format) ?? "–")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
            }
            .frame(width: 112, alignment: .leading)
            MetricSparkline(curve: curve, analysis: analysis, domain: domain, now: model.currentTime) { t in
                model.scrub(to: t)
            }
            .frame(height: 40)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One metric's line over the swing. Faint: the setup level and the top and
/// impact times. White: the playhead.
struct MetricSparkline: View {
    let curve: MetricCurve
    let analysis: SwingAnalysis
    let domain: ClosedRange<Double>
    let now: TimeInterval
    let seek: (TimeInterval) -> Void

    /// The level the curve is compared with: 0 for changes, the setup value for the lean.
    private var reference: Double? {
        switch curve.metric {
        case .gripKnee, .headHeight: return 0
        case .torsoLean: return analysis.mark(.p1).flatMap { curve.value(at: $0.time) } ?? curve.points.first?.value
        }
    }

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let values = curve.points.map(\.value) + (reference.map { [$0] } ?? [])
                guard let lo = values.min(), let hi = values.max() else { return }
                let pad = max((hi - lo) * 0.15, curve.metric == .torsoLean ? 2 : 0.02)
                let yLo = lo - pad, yHi = hi + pad
                func x(_ t: Double) -> CGFloat {
                    CGFloat((t - domain.lowerBound) / (domain.upperBound - domain.lowerBound)) * size.width
                }
                func y(_ v: Double) -> CGFloat { CGFloat((yHi - v) / (yHi - yLo)) * size.height }

                for p in [PPosition.p4, .p7] {
                    guard let t = analysis.mark(p)?.time else { continue }
                    var tick = Path()
                    tick.move(to: CGPoint(x: x(t), y: 0))
                    tick.addLine(to: CGPoint(x: x(t), y: size.height))
                    context.stroke(tick, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
                }
                if let reference {
                    var base = Path()
                    base.move(to: CGPoint(x: 0, y: y(reference)))
                    base.addLine(to: CGPoint(x: size.width, y: y(reference)))
                    context.stroke(base, with: .color(.secondary.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                var line = Path()
                var last: TimeInterval?
                for point in curve.points {
                    let p = CGPoint(x: x(point.time), y: y(point.value))
                    if let last, point.time - last <= MetricCurve.maxGap { line.addLine(to: p) } else { line.move(to: p) }
                    last = point.time
                }
                context.stroke(line, with: .color(curve.metric.color),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                if domain.contains(now) {
                    var head = Path()
                    head.move(to: CGPoint(x: x(now), y: 0))
                    head.addLine(to: CGPoint(x: x(now), y: size.height))
                    context.stroke(head, with: .color(.white.opacity(0.9)), lineWidth: 1.5)
                    if let v = curve.value(at: now) {
                        let dot = CGRect(x: x(now) - 4, y: y(v) - 4, width: 8, height: 8)
                        context.fill(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .color(Color(uiColor: .systemBackground)))
                        context.fill(Path(ellipseIn: dot), with: .color(curve.metric.color))
                    }
                }
            }
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let f = min(max(g.location.x / max(geo.size.width, 1), 0), 1)
                seek(domain.lowerBound + Double(f) * (domain.upperBound - domain.lowerBound))
            })
        }
    }
}

/// Under the video while a guided replay runs: the stages, what is said at
/// this stop, and buttons to mute or stop.
struct GuidePanel: View {
    @ObservedObject var model: ReplayModel
    let analysis: SwingAnalysis
    let language: CoachLanguage
    @Binding var voice: Bool
    private var L: Loc { Loc(lang: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(SwingGuide.stops(analysis).map(\.stage)) { stage in
                    let current = model.guideStop?.stage == stage
                    Text(stage.title(language))
                        .font(.footnote.weight(current ? .semibold : .regular))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(current ? Color(uiColor: .tertiarySystemFill) : .clear, in: Capsule())
                        .foregroundStyle(current ? .primary : .secondary)
                }
                Spacer(minLength: 0)
                Button { voice.toggle() } label: {
                    Image(systemName: voice ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(voice ? L("Sound on", "声音开") : L("Sound off", "声音关"))
                Button { model.stopGuide() } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel(L("Stop guided replay", "停止引导回放"))
            }
            .font(.title3)
            if let stop = model.guideStop {
                let caption = SwingGuide.caption(stop, analysis.handedness, language)
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: stop.faults.first.map { Theme.symbol($0.severity) } ?? "checkmark.circle.fill")
                        .foregroundStyle(stop.faults.first.map { Theme.color($0.severity) } ?? .green)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(caption.said)
                            .font(.body.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if let more = caption.more {
                            Text(more)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .transition(.opacity)
            } else {
                Text(L("Playing slowly to the next stop…", "慢速播放到下一个位置…"))
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .animation(.easeInOut(duration: 0.2), value: model.guideStop)
    }
}

/// The zoomed-in frame at a guided stop, labelled with the stage.
struct GuideZoomInset: View {
    let image: UIImage
    let title: String

    var body: some View {
        VStack(spacing: 6) {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: 110, height: 110)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
        }
        .padding(8)
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
