import AVFoundation
import SwiftUI

/// Seeks an AVPlayer to the latest requested time without queueing up every
/// request: while one seek runs, newer ones replace the waiting one.
@MainActor
final class ChaseSeeker {
    let player: AVPlayer
    private var waiting: CMTime?
    private var busy = false

    init(player: AVPlayer) { self.player = player }

    func seek(to seconds: Double) {
        waiting = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        if !busy { next() }
    }

    private func next() {
        guard let time = waiting else {
            busy = false
            return
        }
        waiting = nil
        busy = true
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.next() }
        }
    }
}

enum VideoInfo {
    /// The upright picture size, the length and the frame length of a video.
    static func load(_ url: URL) async -> (size: CGSize, duration: Double, frameLength: Double)? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform),
              let duration = try? await asset.load(.duration) else { return nil }
        let shown = CGRect(origin: .zero, size: size).applying(transform)
        let fps = (try? await track.load(.nominalFrameRate)) ?? 0
        return (CGSize(width: abs(shown.width), height: abs(shown.height)), duration.seconds,
                fps > 0 ? 1 / Double(fps) : 1.0 / 30)
    }
}

/// Your swing and a pro's, played in step: both reach each P position together,
/// whatever the speed of either video (a slow-motion pro clip is fine).
@MainActor
final class CompareModel: ObservableObject {
    enum Layout: String, CaseIterable, Identifiable {
        case sideBySide, overlay
        var id: String { rawValue }
    }

    struct Side {
        let player: AVPlayer
        let seeker: ChaseSeeker
        let poses: [BodyPose]
        let analysis: SwingAnalysis
        let timeline: SwingTimeline
        var imageSize = CGSize(width: 1080, height: 1920)
        var duration: Double = 0
        var frameLength = 1.0 / 30

        @MainActor init?(recording: Recording, analysis: SwingAnalysis) {
            guard let timeline = SwingTimeline(analysis) else { return nil }
            player = AVPlayer(url: recording.videoURL)
            player.isMuted = true
            seeker = ChaseSeeker(player: player)
            poses = recording.loadPoses().sorted { $0.time < $1.time }
            self.analysis = analysis
            self.timeline = timeline
        }

        func time(at u: Double) -> Double {
            let t = timeline.time(at: u)
            return duration > 0 ? min(max(0, t), duration) : max(0, t)
        }

        func pose(at u: Double) -> BodyPose? { BodyPose.at(time(at: u), in: poses, maxGap: 0.12) }

        /// The frame shown at progress `u`, counted from the start of the video.
        func frame(at u: Double) -> Int { Int((time(at: u) / frameLength).rounded()) }
    }

    @Published var mine: Side
    @Published var pro: Side
    @Published var progress: Double
    @Published var isPlaying = false
    @Published var rate = 0.25
    let aligner: PoseAligner?

    private var timer: Timer?
    private var lastTick: Date?

    init?(mine recording: Recording, swing: Int, pro: ProReference) {
        let analyses = recording.loadAnalyses()
        guard analyses.indices.contains(swing), let proAnalysis = pro.analysis,
              let me = Side(recording: recording, analysis: analyses[swing]),
              let them = Side(recording: pro.recording, analysis: proAnalysis) else { return nil }
        mine = me
        self.pro = them
        aligner = PoseAligner(from: proAnalysis, to: analyses[swing])
        progress = 0
        Task {
            if let info = await VideoInfo.load(recording.videoURL) {
                self.mine.imageSize = info.size
                self.mine.duration = info.duration
                self.mine.frameLength = info.frameLength
            }
            if let info = await VideoInfo.load(pro.recording.videoURL) {
                self.pro.imageSize = info.size
                self.pro.duration = info.duration
                self.pro.frameLength = info.frameLength
            }
            self.seek(to: self.range.lowerBound)
        }
    }

    /// The progress both swings cover.
    var range: ClosedRange<Double> {
        let a = mine.timeline.range, b = pro.timeline.range
        let lo = max(a.lowerBound, b.lowerBound), hi = min(a.upperBound, b.upperBound)
        return lo < hi ? lo...hi : a
    }

    /// The P position nearest the playhead.
    var position: PPosition {
        PPosition(rawValue: Int(min(9, max(0, progress.rounded()))) + 1) ?? .p1
    }

    var myPose: BodyPose? { mine.pose(at: progress) }
    var proPose: BodyPose? { pro.pose(at: progress) }
    var alignedProPose: BodyPose? { proPose.flatMap { aligner?.map($0) } }

    var metrics: [CompareMetric] {
        guard let a = myPose, let b = proPose else { return [] }
        return SwingComparer.metrics(mine: .init(pose: a, analysis: mine.analysis),
                                     pro: .init(pose: b, analysis: pro.analysis))
    }

    func seek(to u: Double) {
        progress = min(max(u, range.lowerBound), range.upperBound)
        mine.seeker.seek(to: mine.time(at: progress))
        pro.seeker.seek(to: pro.time(at: progress))
    }

    func jump(to p: PPosition) {
        pause()
        seek(to: Double(p.rawValue - 1))
    }

    /// To the previous or next P position.
    func stepPosition(_ direction: Int) {
        pause()
        let target = direction > 0 ? (progress + 0.01).rounded(.up) : (progress - 0.01).rounded(.down)
        seek(to: target)
    }

    /// One frame back or on: the next frame of either video, so every frame
    /// of both is shown (a slow-motion pro clip moves on most steps, your
    /// real-time swing only now and then, or the other way round).
    @discardableResult
    func stepFrame(_ direction: Int) -> Bool {
        pause()
        guard let next = SwingTimeline.nextFrame(
            from: progress, direction: direction,
            [(mine.timeline, mine.frameLength), (pro.timeline, pro.frameLength)], in: range) else { return false }
        seek(to: next)
        return true
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        if progress >= range.upperBound - 0.01 { seek(to: range.lowerBound) }
        isPlaying = true
        lastTick = Date()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func pause() {
        isPlaying = false
        timer?.invalidate()
        timer = nil
    }

    /// Plays at your swing's own speed (times the chosen rate); the pro follows.
    private func tick() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick ?? now)
        lastTick = now
        let t = mine.timeline.time(at: progress) + dt * rate
        let next = mine.timeline.progress(at: t)
        if next >= range.upperBound {
            seek(to: range.upperBound)
            pause()
        } else {
            seek(to: next)
        }
    }
}

struct CompareView: View {
    @StateObject private var model: CompareModel
    let proName: String
    @AppStorage("coachLanguage") private var language: CoachLanguage = .en
    @AppStorage("compareLayout") private var layout: CompareModel.Layout = .sideBySide
    @AppStorage("showGuides") private var showGuides = true

    init(model: CompareModel, proName: String) {
        _model = StateObject(wrappedValue: model)
        self.proName = proName
    }

    private var L: Loc { Loc(lang: language) }
    private static let proColor = Color.cyan

    var body: some View {
        VStack(spacing: 0) {
            videos.frame(minHeight: 300, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(scrub)
                .overlay(alignment: .top) { frameCounter }
            VStack(spacing: 10) {
                Picker(L("Layout", "显示方式"), selection: $layout) {
                    Text(L("Side by side", "并排")).tag(CompareModel.Layout.sideBySide)
                    Text(L("Overlay", "叠加")).tag(CompareModel.Layout.overlay)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                positionButtons
                Slider(value: Binding(get: { model.progress }, set: { model.pause(); model.seek(to: $0) }),
                       in: model.range)
                    .padding(.horizontal)
                transport
                metricsList
            }
            .padding(.top, 10)
            .background(Color(uiColor: .systemBackground))
            .layoutPriority(1)
        }
        .background(Color.black)
        .navigationTitle(L("Compare", "对比"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .onDisappear { model.pause() }
        .preferredColorScheme(.dark)
    }

    // MARK: Frame by frame

    /// A sideways drag over the videos moves a frame for every few points.
    @State private var scrubbed: CGFloat = 0
    private static let pointsPerFrame: CGFloat = 10

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                var steps = Int((value.translation.width - scrubbed) / Self.pointsPerFrame)
                while steps != 0 {
                    let dir = steps > 0 ? 1 : -1
                    model.stepFrame(dir)
                    scrubbed += CGFloat(dir) * Self.pointsPerFrame
                    steps -= dir
                }
            }
            .onEnded { _ in scrubbed = 0 }
    }

    private var frameCounter: some View {
        HStack(spacing: 12) {
            Label(L("Frame \(model.mine.frame(at: model.progress))", "第 \(model.mine.frame(at: model.progress)) 帧"),
                  systemImage: "circle.fill").foregroundStyle(.green)
            Label(L("Frame \(model.pro.frame(at: model.progress))", "第 \(model.pro.frame(at: model.progress)) 帧"),
                  systemImage: "circle.fill").foregroundStyle(Self.proColor)
        }
        .labelStyle(FrameLabelStyle())
        .font(.caption.weight(.semibold).monospacedDigit())
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glass(in: Capsule())
        .padding(8)
        .allowsHitTesting(false)
    }

    private struct FrameLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 5) {
                configuration.icon.font(.system(size: 7))
                configuration.title.foregroundStyle(.white)
            }
        }
    }

    // MARK: Videos

    @ViewBuilder private var videos: some View {
        switch layout {
        case .sideBySide:
            HStack(spacing: 2) {
                pane(model.mine, pose: model.myPose, color: .green, label: L("You", "你"))
                pane(model.pro, pose: model.proPose, color: Self.proColor, label: proName)
            }
        case .overlay:
            ZStack {
                PlayerLayerView(player: model.mine.player)
                SkeletonOverlay(pose: model.myPose, imageSize: model.mine.imageSize, fit: .fit,
                                lines: headBox(model.mine, pose: model.myPose))
                SkeletonOverlay(pose: model.alignedProPose, imageSize: model.mine.imageSize, fit: .fit,
                                boneColor: Self.proColor)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 12) {
                    legend(.green, L("You", "你"))
                    legend(Self.proColor, proName)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glass(in: Capsule())
                .padding(10)
            }
            .overlay {
                if model.aligner == nil {
                    Text(L("Overlay needs the body seen at address in both videos.",
                           "叠加需要两个视频的准备姿势都识别到身体。"))
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .card()
                        .padding()
                }
            }
        }
    }

    private func pane(_ side: CompareModel.Side, pose: BodyPose?, color: Color, label: String) -> some View {
        ZStack {
            PlayerLayerView(player: side.player)
            SkeletonOverlay(pose: pose, imageSize: side.imageSize, fit: .fit,
                            lines: headBox(side, pose: pose), boneColor: color)
        }
        .overlay(alignment: .bottom) { legend(color, label).padding(.horizontal, 10).padding(.vertical, 6)
            .glass(in: Capsule()).padding(8) }
        .clipped()
    }

    /// The side's head box at the playhead (see `HeadBox`), if guides are on.
    private func headBox(_ side: CompareModel.Side, pose: BodyPose?) -> [OverlayLine] {
        guard showGuides else { return [] }
        let box = OverlayLine.headBox(HeadBox(side.analysis), pose: pose, time: side.time(at: model.progress),
                                      freeAfter: HeadBox.freeAfter(side.analysis))
        return box.map { [$0] } ?? []
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.caption.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(.white)
    }

    // MARK: Controls

    private var positionButtons: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(PPosition.allCases) { p in
                    let current = abs(model.progress - Double(p.rawValue - 1)) < 0.05
                    Button { model.jump(to: p) } label: {
                        Text(p.label)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(current ? Color.accentColor : Color(uiColor: .tertiarySystemFill),
                                        in: Capsule())
                            .foregroundStyle(current ? Color.black : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(p.label), \(p.title(language))")
                }
            }
            .padding(.horizontal)
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            Menu {
                Picker(L("Speed", "速度"), selection: $model.rate) {
                    Text("1/8×").tag(0.125)
                    Text("1/4×").tag(0.25)
                    Text("1/2×").tag(0.5)
                    Text("1×").tag(1.0)
                }
            } label: {
                Text(model.rate == 1 ? "1×" : "1/\(Int((1 / model.rate).rounded()))×")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .frame(width: 58, height: 34)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
            }
            Spacer()
            Button { model.stepPosition(-1) } label: { Image(systemName: "backward.end.fill") }
                .accessibilityLabel(L("Previous position", "上一个位置"))
            Spacer()
            RepeatButton(systemImage: "backward.frame.fill") { model.stepFrame(-1) }
                .accessibilityLabel(L("Back one frame", "后退一帧"))
            Spacer()
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 32))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(model.isPlaying ? L("Pause", "暂停") : L("Play", "播放"))
            Spacer()
            RepeatButton(systemImage: "forward.frame.fill") { model.stepFrame(1) }
                .accessibilityLabel(L("Forward one frame", "前进一帧"))
            Spacer()
            Button { model.stepPosition(1) } label: { Image(systemName: "forward.end.fill") }
                .accessibilityLabel(L("Next position", "下一个位置"))
        }
        .font(.title3)
        .foregroundStyle(.primary)
        .padding(.horizontal, 24)
    }

    // MARK: Numbers

    private var metricsList: some View {
        let metrics = model.metrics
        let standouts = Set(SwingComparer.standouts(metrics).map(\.kind))
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("\(model.position.label) · \(model.position.title(language))")
                        .font(.headline)
                    Spacer()
                    angleWarning
                }
                .padding(.bottom, 8)
                if metrics.isEmpty {
                    Text(L("No body found in one of the videos here.", "这一帧有一边没有识别到身体。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("").frame(maxWidth: .infinity, alignment: .leading)
                        Text(L("You", "你")).frame(width: 64, alignment: .trailing)
                        Text(L("Pro", "职业")).frame(width: 64, alignment: .trailing)
                        Text(L("Diff", "差")).frame(width: 64, alignment: .trailing)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
                    VStack(spacing: 0) {
                        ForEach(metrics) { m in
                            row(m, highlighted: standouts.contains(m.kind))
                            if m.kind != metrics.last?.kind { Divider().padding(.leading, 12) }
                        }
                    }
                    .background(Color(uiColor: .secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Text(L("Each golfer is measured from their own address, in their own body heights, so size and camera distance don't matter. Differences worth a look are in orange.",
                           "每个人都按自己的准备姿势和身高来量，所以身材和拍摄距离不影响比较。差得比较多的会标成橙色。"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .frame(height: 230)
    }

    @ViewBuilder private var angleWarning: some View {
        if model.mine.analysis.angle != model.pro.analysis.angle {
            Label(L("Different camera angles", "拍摄角度不同"), systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
        }
    }

    private func row(_ m: CompareMetric, highlighted: Bool) -> some View {
        HStack {
            Text(name(m.kind))
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(format(m.mine, m.kind, signed: false)).frame(width: 64, alignment: .trailing)
            Text(format(m.pro, m.kind, signed: false)).frame(width: 64, alignment: .trailing)
            Text(format(m.difference, m.kind, signed: true))
                .fontWeight(m.isNotable ? .semibold : .regular)
                .foregroundStyle(m.isNotable ? Color.orange : .secondary)
                .frame(width: 64, alignment: .trailing)
        }
        .font(.subheadline.monospacedDigit())
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(highlighted ? Color.orange.opacity(0.12) : .clear)
    }

    private func format(_ v: Double, _ kind: CompareMetric.Kind, signed: Bool) -> String {
        switch kind.unit {
        case .degrees: return String(format: signed ? "%+.0f°" : "%.0f°", v)
        default: return String(format: signed ? "%+.0f%%" : "%.0f%%", v * 100)
        }
    }

    private func name(_ kind: CompareMetric.Kind) -> String {
        let right = model.mine.analysis.handedness == .right
        let faceOn = model.mine.analysis.angle == .faceOn
        switch kind {
        case .spine: return faceOn ? L("Spine lean", "身体侧倾") : L("Spine tilt", "脊柱前倾")
        case .leadArm: return L("Lead arm angle", right ? "左臂角度" : "右臂角度")
        case .leadElbow: return L("Lead elbow", right ? "左肘角度" : "右肘角度")
        case .trailForearm: return L("Trail forearm lean", right ? "右前臂倾斜" : "左前臂倾斜")
        case .handsHeight: return L("Hands height", "手的高度")
        case .handsDepth: return faceOn ? L("Hands toward target", "手往目标方向") : L("Hands toward ball", "手往球的方向")
        case .hipShift: return faceOn ? L("Hips toward target", "髋往目标方向") : L("Hips toward ball", "臀部往球的方向")
        case .headHeight: return L("Head height", "头的高低")
        }
    }
}


/// A button that acts once on a tap and keeps acting, 12 times a second,
/// while held (for stepping frame by frame). Stops when the action can't go on.
struct RepeatButton: View {
    let systemImage: String
    let action: () -> Bool
    @State private var timer: Timer?

    init(systemImage: String, action: @escaping () -> Bool) {
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Image(systemName: systemImage)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .onTapGesture { _ = action() }
            .onLongPressGesture(minimumDuration: 0.3, perform: {}, onPressingChanged: { pressing in
                timer?.invalidate()
                timer = nil
                guard pressing else { return }
                timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in
                    MainActor.assumeIsolated { startRepeating() }
                }
            })
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { _ = action() }
    }

    private func startRepeating() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { t in
            MainActor.assumeIsolated {
                if !action() { t.invalidate() }
            }
        }
    }
}
