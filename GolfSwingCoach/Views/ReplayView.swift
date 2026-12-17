import AVFoundation
import SwiftUI

/// Plays a recorded swing with its pose track, in slow motion and frame by frame.
@MainActor
final class ReplayModel: ObservableObject {
    nonisolated let player: AVPlayer
    let recording: Recording
    let poses: [BodyPose]
    @Published var analyses: [SwingAnalysis]
    @Published var selected = 0 { didSet { if selected != oldValue { loadThumbnails() } } }
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var imageSize = CGSize(width: 1080, height: 1920)
    @Published var isPlaying = false
    @Published var rate: Float = 0.25
    /// A still frame for each P position of the selected swing.
    @Published var thumbnails: [PPosition: UIImage] = [:]
    /// The club head at the top (P4), enlarged, with what was read from it. Down the line only.
    @Published var topClub: TopClub?

    nonisolated(unsafe) private var observer: Any?
    private var frameDuration = 1.0 / 120
    private var thumbnailTask: Task<Void, Never>?
    private var topClubTask: Task<Void, Never>?

    init(recording: Recording) {
        self.recording = recording
        player = AVPlayer(url: recording.videoURL)
        poses = recording.loadPoses().sorted { $0.time < $1.time }
        analyses = recording.loadAnalyses()
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 120), queue: .main) {
            [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentTime = time.seconds
                self.isPlaying = self.player.rate != 0
            }
        }
        Task { await loadTrackInfo(recording.videoURL) }
    }

    deinit {
        if let observer { player.removeTimeObserver(observer) }
    }

    private func loadTrackInfo(_ url: URL) async {
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration) { duration = d.seconds }
        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            if let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) {
                // Poses are in the upright picture, so use the displayed size.
                let shown = CGRect(origin: .zero, size: size).applying(transform)
                imageSize = CGSize(width: abs(shown.width), height: abs(shown.height))
            }
            if let fps = try? await track.load(.nominalFrameRate), fps > 0 { frameDuration = 1 / Double(fps) }
        }
        if let first = analysis { seek(to: max(0, first.startTime - 0.2)) }
        loadThumbnails()
    }

    var analysis: SwingAnalysis? { analyses.indices.contains(selected) ? analyses[selected] : nil }

    /// Pose nearest to the current playback time.
    var currentPose: BodyPose? {
        guard !poses.isEmpty else { return nil }
        var lo = 0, hi = poses.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if poses[mid].time < currentTime { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0, abs(poses[lo - 1].time - currentTime) < abs(poses[lo].time - currentTime) { lo -= 1 }
        // Ignore poses too far away in time (tracking dropped out).
        return abs(poses[lo].time - currentTime) < 0.1 ? poses[lo] : nil
    }

    /// Hand positions from the takeaway of the swing being shown up to now
    /// (the last 2.5 s outside a swing), to draw the hands' swing arc so far.
    var handTrail: [CGPoint] {
        let now = currentTime
        var from = now - 2.5
        if let a = analysis, now >= a.takeawayTime - 0.1 {
            let end = a.positions.map(\.time).max() ?? now
            if now <= end + 1 { from = a.takeawayTime - 0.1 }
        }
        return poses.filter { $0.time <= now && $0.time >= from }.compactMap(\.hands)
    }

    /// The analysis being shown, or the first one, for the ball mark.
    var ball: CGPoint? { analysis?.effectiveBall ?? analyses.first?.effectiveBall }

    /// The P position at the playhead (within 40 ms), for highlighting.
    var currentPosition: PPosition? {
        guard let nearest = analysis?.positions.min(by: { abs($0.time - currentTime) < abs($1.time - currentTime) }),
              abs(nearest.time - currentTime) < 0.04 else { return nil }
        return nearest.position
    }

    /// The worst result of the checks measured at this position.
    func severity(at position: PPosition) -> Severity? {
        analysis?.findings.filter { $0.position == position }.map(\.severity).max()
    }

    /// Marks the ball and re-runs the checks for every swing in this video.
    func setBall(_ point: CGPoint) {
        analyses = analyses.map { SwingAnalyzer.recheck($0, ball: .some(point)) }
        recording.save(analyses: analyses)
    }

    /// Reads the club head from the full-size frame at P4 (the live camera keeps
    /// only small frames, too small for the head), off the main thread.
    func loadTopClub() {
        topClubTask?.cancel()
        topClub = nil
        guard let a = analysis, a.angle == .downTheLine, let p4 = a.mark(.p4) else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: recording.videoURL))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        topClubTask = Task { [weak self] in
            let time = CMTime(seconds: max(0, p4.time), preferredTimescale: 600)
            guard let (image, _) = try? await generator.image(at: time) else { return }
            let found = await Task.detached(priority: .userInitiated) { TopClub.make(image, analysis: a) }.value
            guard !Task.isCancelled else { return }
            self?.topClub = found
        }
    }

    func loadThumbnails() {
        loadTopClub()
        thumbnailTask?.cancel()
        thumbnails = [:]
        guard let marks = analysis?.positions.sorted(by: { $0.position < $1.position }) else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: recording.videoURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 240)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 240)
        thumbnailTask = Task { [weak self] in
            for mark in marks {
                let time = CMTime(seconds: max(0, mark.time), preferredTimescale: 600)
                guard let (image, _) = try? await generator.image(at: time) else { continue }
                guard !Task.isCancelled else { return }
                self?.thumbnails[mark.position] = UIImage(cgImage: image)
            }
        }
    }

    func togglePlay() {
        if player.rate != 0 {
            player.pause()
        } else {
            if duration > 0, currentTime >= duration - 0.05 { seek(to: 0) }
            player.rate = rate
        }
        isPlaying = player.rate != 0
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        if player.rate != 0 { player.rate = newRate }
    }

    func seek(to seconds: Double) {
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func step(frames: Int) {
        player.pause()
        isPlaying = false
        seek(to: min(max(0, currentTime + Double(frames) * frameDuration), duration))
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func jump(to position: PPosition) {
        guard let mark = analysis?.mark(position) else { return }
        pause()
        seek(to: mark.time)
    }
}

/// The club head at the top, cut out of the video frame and enlarged.
struct TopClub {
    let image: UIImage
    let reading: ClubfaceReading

    static func make(_ frame: CGImage, analysis: SwingAnalysis) -> TopClub? {
        guard let luma = LumaFrame(cgImage: frame, time: 0),
              let reading = ClubfaceEstimator.reading(analysis, frame: luma) else { return nil }
        let W = CGFloat(frame.width), H = CGFloat(frame.height)
        let side = CGFloat(reading.zoom) * H
        let size = 360
        let s = CGFloat(size) / side
        guard side > 4, let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.interpolationQuality = .high
        // Put the head in the middle (the context's y axis points up).
        let hx = reading.head.x * W, hy = reading.head.y * H
        let half = CGFloat(size) / 2
        context.draw(frame, in: CGRect(x: half - hx * s, y: half - (H - hy) * s, width: W * s, height: H * s))
        guard let cut = context.makeImage() else { return nil }
        return TopClub(image: UIImage(cgImage: cut), reading: reading)
    }
}

/// The enlarged club head at the top, with the lead forearm's angle drawn
/// through it (yellow) and the leading edge as read from the picture (red).
struct TopClubInset: View {
    let club: TopClub
    let handedness: Handedness
    let language: CoachLanguage
    private var L: Loc { Loc(lang: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Image(uiImage: club.image)
                    .resizable()
                    .interpolation(.high)
                Canvas { context, size in
                    func draw(_ degrees: Double, _ color: Color, dashed: Bool) {
                        let a = degrees * .pi / 180, r = size.width * 0.48
                        let c = CGPoint(x: size.width / 2, y: size.height / 2)
                        var path = Path()
                        path.move(to: CGPoint(x: c.x - r * cos(a), y: c.y + r * sin(a)))
                        path.addLine(to: CGPoint(x: c.x + r * cos(a), y: c.y - r * sin(a)))
                        context.stroke(path, with: .color(color.opacity(0.8)),
                                       style: StrokeStyle(lineWidth: 2, dash: dashed ? [6, 4] : []))
                    }
                    if let arm = club.reading.forearmAngle { draw(arm, .yellow, dashed: true) }
                    if let edge = club.reading.edgeAngle, club.reading.elongation >= ClubfaceEstimator.minElongation {
                        draw(edge, .red, dashed: false)
                    }
                }
            }
            .frame(width: 150, height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.6), lineWidth: 1))

            Text(verdictText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
            Text(L("Yellow: \(handedness == .right ? "left" : "right") forearm. Leading edge parallel = square, more upright (toe down) = open, flatter (face to sky) = closed.",
                   "黄线：\(handedness == .right ? "左" : "右")前臂。杆面前缘与它平行 = 正；更竖直（趾朝下）= 开；更平（杆面朝天）= 关。"))
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 150)
        .padding(8)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    private var verdictText: String {
        switch club.reading.verdict {
        case .open?: return L("Red (estimate): face open", "红线（估计）：杆面偏开")
        case .square?: return L("Red (estimate): face square", "红线（估计）：杆面正")
        case .closed?: return L("Red (estimate): face closed", "红线（估计）：杆面偏关")
        case nil: return L("Clubface at the top: judge by eye", "顶点杆面：请目测判断")
        }
    }
}

struct ReplayView: View {
    @StateObject private var model: ReplayModel
    let handedness: Handedness
    @AppStorage("coachLanguage") private var language: CoachLanguage = .en
    @State private var handSpeeds = HandSpeedLog.load()
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss
    @AppStorage("showTracking") private var showTracking = false
    @AppStorage("showGuides") private var showGuides = true

    init(recording: Recording, handedness: Handedness) {
        _model = StateObject(wrappedValue: ReplayModel(recording: recording))
        self.handedness = handedness
    }

    private var L: Loc { Loc(lang: language) }

    private var lines: [OverlayLine] {
        guard showGuides, let a = model.analysis, let address = a.address else { return [] }
        var lines = OverlayLine.reference(address: address, angle: a.angle, handedness: a.handedness,
                                          ball: a.effectiveBall)
        if a.angle == .downTheLine, let spine = OverlayLine.spine(model.currentPose) { lines.append(spine) }
        if let p = model.currentPosition, let reading = a.shaft(p) {
            lines.append(p == .p4 ? .clubAtTop(reading, analysis: a) : .shaft(reading, analysis: a))
        }
        if let window = a.armTriangleWindow, window.contains(model.currentTime) {
            if let triangle = OverlayLine.armTriangle(model.currentPose) { lines.append(triangle) }
            if let arm = OverlayLine.leadArm(model.currentPose, handedness: a.handedness) { lines.append(arm) }
            if let forearm = OverlayLine.trailForearm(model.currentPose, handedness: a.handedness) { lines.append(forearm) }
        }
        return lines
    }

    var body: some View {
        VStack(spacing: 0) {
            video
                .frame(minHeight: 320, maxHeight: .infinity)

            VStack(spacing: 12) {
                if model.analyses.count > 1 {
                    Picker(L("Swing", "挥杆"), selection: $model.selected) {
                        ForEach(model.analyses.indices, id: \.self) { i in
                            Text(L("Swing \(i + 1)", "第 \(i + 1) 杆")).tag(i)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                }
                if let analysis = model.analysis {
                    PositionStrip(model: model, analysis: analysis, language: language)
                }
                PositionSlider(model: model)
                    .padding(.horizontal)
                transport
                if let analysis = model.analysis {
                    FindingsList(analysis: analysis, language: language,
                                 handSpeed: handSpeeds.speed(for: analysis.id)) { model.pause(); model.seek(to: $0) }
                        .frame(height: 180)
                } else {
                    Text(L("No swing analysis for this video.", "这个视频没有挥杆分析。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.bottom)
                }
            }
            .padding(.top, 12)
            .background(Theme.deep)
            .layoutPriority(1)
        }
        .background(Color.black)
        .navigationTitle(L("Replay", "回放"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Theme.deep, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            if let a = model.analysis {
                ToolbarItem(placement: .topBarTrailing) { Chip(text: a.angle.name(language)) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showGuides.toggle() } label: {
                    Label(showGuides ? L("Hide guide lines", "关掉指示线") : L("Show guide lines", "显示指示线"),
                          systemImage: showGuides ? "eye" : "eye.slash")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label(L("Delete", "删除"), systemImage: "trash")
                }
                .tint(Theme.major)
            }
        }
        .confirmationDialog(L("Delete this swing?", "删除这一杆？"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("Delete", "删除"), role: .destructive) {
                model.player.pause()
                model.recording.delete()
                dismiss()
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("The video and its analysis are removed from this phone. This can't be undone.",
                   "视频和分析会从手机上删除，无法恢复。"))
        }
        .onDisappear { model.player.pause() }
        .preferredColorScheme(.dark)
    }

    private var video: some View {
        ZStack(alignment: .topLeading) {
            PlayerLayerView(player: model.player)
            SkeletonOverlay(pose: model.currentPose, imageSize: model.imageSize, fit: .fit,
                            handTrail: showGuides ? model.handTrail : [], lines: lines,
                            ball: showGuides ? model.ball : nil,
                            marked: model.analysis?.angle == .faceOn ? model.analysis?.handedness.leadHip : nil)
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let p = mapFromView(location, imageSize: model.imageSize, viewSize: geo.size, fit: .fit)
                        guard (0...1).contains(p.x), (0...1).contains(p.y), !model.analyses.isEmpty else { return }
                        model.setBall(p)
                    }
            }
        }
        // Readouts sit at the bottom of the video: on newer iOS the title bar
        // floats over the top of it and would hide them.
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 8) {
                if showTracking {
                    MetricsHUD(pose: model.currentPose, imageSize: model.imageSize, handedness: handedness,
                               captureFPS: 0, poseFPS: 0, language: language)
                }
                if let p = model.currentPosition {
                    Text("\(p.label) · \(p.title(language))")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Theme.green.opacity(0.9), in: Capsule())
                }
            }
            .padding(10)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            if model.currentPosition == .p4, let club = model.topClub {
                TopClubInset(club: club, handedness: model.analysis?.handedness ?? handedness, language: language)
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .clipped()
    }

    private var transport: some View {
        HStack(spacing: 0) {
            Menu {
                Picker(L("Speed", "速度"), selection: Binding(get: { model.rate }, set: { model.setRate($0) })) {
                    Text("1/8×").tag(Float(0.125))
                    Text("1/4×").tag(Float(0.25))
                    Text("1/2×").tag(Float(0.5))
                    Text("1×").tag(Float(1))
                }
            } label: {
                Text(speedLabel)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .frame(width: 58, height: 36)
                    .background(.white.opacity(0.1), in: Capsule())
            }
            Spacer()
            Button { model.step(frames: -1) } label: { Image(systemName: "backward.frame.fill") }
                .accessibilityLabel(L("Back one frame", "后退一帧"))
            Spacer()
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.deep)
                    .frame(width: 58, height: 58)
                    .background(Theme.bright, in: Circle())
            }
            .accessibilityLabel(model.isPlaying ? L("Pause", "暂停") : L("Play", "播放"))
            Spacer()
            Button { model.step(frames: 1) } label: { Image(systemName: "forward.frame.fill") }
                .accessibilityLabel(L("Forward one frame", "前进一帧"))
            Spacer()
            Color.clear.frame(width: 58, height: 36)
        }
        .font(.title3)
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
    }

    private var speedLabel: String {
        switch model.rate {
        case 0.125: return "1/8×"
        case 0.25: return "1/4×"
        case 0.5: return "1/2×"
        default: return "1×"
        }
    }
}

/// P1–P10 as thumbnails. The border shows the worst check result at that position.
struct PositionStrip: View {
    @ObservedObject var model: ReplayModel
    let analysis: SwingAnalysis
    let language: CoachLanguage

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(analysis.positions.sorted { $0.position < $1.position }, id: \.position) { mark in
                        Button { model.jump(to: mark.position) } label: { tile(mark.position) }
                            .buttonStyle(.plain)
                            .id(mark.position)
                            .accessibilityLabel("\(mark.position.label), \(mark.position.title(language))")
                    }
                }
                .padding(.horizontal)
            }
            .onChange(of: model.currentPosition) { _, p in
                guard let p else { return }
                withAnimation { proxy.scrollTo(p, anchor: .center) }
            }
        }
        .frame(height: 104)
    }

    private func tile(_ p: PPosition) -> some View {
        let isCurrent = model.currentPosition == p
        let severity = model.severity(at: p)
        let border: Color = severity.map { $0 == .ok ? Theme.bright.opacity(0.6) : Theme.color($0) }
            ?? .white.opacity(0.15)
        return VStack(spacing: 4) {
            ZStack(alignment: .topLeading) {
                Group {
                    if let image = model.thumbnails[p] {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.white.opacity(0.06))
                            .overlay(ProgressView().controlSize(.small))
                    }
                }
                .frame(width: 54, height: 72)
                .clipped()
                Text(p.label)
                    .font(.system(size: 10, weight: .heavy))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                    .padding(3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isCurrent ? .white : border, lineWidth: isCurrent ? 3 : 2))
            Text(p.short(language))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(isCurrent ? .white : .secondary)
                .lineLimit(1)
                .frame(width: 60)
        }
    }
}

/// The scrubber, with a tick for each P position of the selected swing.
struct PositionSlider: View {
    @ObservedObject var model: ReplayModel

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let inset: CGFloat = 14
                let width = max(geo.size.width - inset * 2, 1)
                ForEach(model.analysis?.positions ?? [], id: \.position) { mark in
                    let x = inset + width * CGFloat(mark.time / max(model.duration, 0.01))
                    Capsule()
                        .fill(mark.position == .p4 || mark.position == .p7 ? Theme.accent : .white.opacity(0.6))
                        .frame(width: 2, height: 8)
                        .position(x: x, y: geo.size.height / 2)
                }
            }
            .frame(height: 8)
            Slider(value: Binding(get: { model.currentTime }, set: { model.seek(to: $0) }),
                   in: 0...max(model.duration, 0.01))
        }
    }
}

/// Every check that ran on the swing, faults first. Tap one to jump to it.
struct FindingsList: View {
    let analysis: SwingAnalysis
    let language: CoachLanguage
    /// Hand speed from the Apple Watch (m/s).
    var handSpeed: Double?
    let seek: (Double) -> Void

    private var L: Loc { Loc(lang: language) }

    private var sorted: [Finding] {
        analysis.findings.sorted {
            $0.severity != $1.severity ? $0.severity > $1.severity : $0.check.priority < $1.check.priority
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                summary
                ForEach(sorted) { finding in
                    Button {
                        if let p = finding.position, let mark = analysis.mark(p) { seek(mark.time) }
                    } label: {
                        row(finding)
                    }
                    .buttonStyle(.plain)
                }
                if analysis.angle == .downTheLine, analysis.effectiveBall == nil {
                    Label(L("Tap the ball in the video to draw the shaft-plane line.", "在视频里点一下球，画出杆身平面线。"),
                          systemImage: "hand.tap")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
    }

    private var summary: some View {
        let faults = analysis.faults.count
        return HStack(spacing: 8) {
            Text(faults == 0 ? L("No faults", "没有问题") : L("\(faults) to work on", "\(faults) 个问题"))
                .font(.headline)
                .foregroundStyle(faults == 0 ? Theme.bright : .white)
            Spacer()
            if let mode = analysis.mode {
                Chip(text: mode.short(language), color: Theme.accent.opacity(0.35))
            } else if let tempo = analysis.tempo {
                Chip(text: String(format: L("Tempo %.1f:1", "节奏 %.1f:1"), tempo))
            }
            if let handSpeed {
                Chip(text: L("Hands ", "手速 ") + SpeedUnit.text(handSpeed, language))
            }
            if let back = analysis.backswingSeconds, let down = analysis.downswingSeconds {
                Chip(text: String(format: "%.2fs / %.2fs", back, down))
            }
        }
    }

    private func row(_ f: Finding) -> some View {
        let h = analysis.handedness
        let color = Theme.color(f.severity)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: f.severity == .ok ? "checkmark.circle.fill"
                  : f.severity == .major ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(color)
                .font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text(Phrases.checkName(f.check, h, language)).font(.subheadline.bold())
                if f.isFault {
                    Text(Phrases.fault(f, h, language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                Text(Phrases.value(f, language))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(f.isFault ? color : .secondary)
                if let p = f.position { Text(p.label).font(.caption2.weight(.bold)).foregroundStyle(.secondary) }
            }
        }
        .padding(12)
        .background(.white.opacity(f.isFault ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// AVPlayerLayer with aspect-fit, so the overlay can map joints exactly.
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {}

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
