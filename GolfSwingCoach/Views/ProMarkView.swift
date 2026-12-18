import AVFoundation
import SwiftUI

/// Check where the P positions of a pro clip landed, or mark the swing by
/// hand when none was found: scrub to address, the top, impact and the
/// finish, and set each. The positions between are placed from those four.
struct ProMarkView: View {
    let pro: ProReference
    var onSave: () -> Void

    @AppStorage("coachLanguage") private var language: CoachLanguage = .en
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer
    @State private var seeker: ChaseSeeker
    @State private var poses: [BodyPose]
    @State private var time: Double = 0
    @State private var duration: Double = 0
    @State private var imageSize = CGSize(width: 1080, height: 1920)
    @State private var marks: [PPosition: Double] = [:]
    @State private var found: SwingAnalysis?
    @State private var frameStep = 1.0 / 30

    private static let anchors: [PPosition] = [.p1, .p4, .p7, .p10]

    init(pro: ProReference, onSave: @escaping () -> Void) {
        self.pro = pro
        self.onSave = onSave
        let player = AVPlayer(url: pro.recording.videoURL)
        player.isMuted = true
        _player = State(initialValue: player)
        _seeker = State(initialValue: ChaseSeeker(player: player))
        _poses = State(initialValue: pro.recording.loadPoses().sorted { $0.time < $1.time })
        let a = pro.analysis
        _found = State(initialValue: a)
        var marks: [PPosition: Double] = [:]
        for p in Self.anchors { if let t = a?.mark(p)?.time { marks[p] = t } }
        _marks = State(initialValue: marks)
    }

    private var L: Loc { Loc(lang: language) }

    private var inOrder: Bool {
        let times = Self.anchors.compactMap { marks[$0] }
        return times.count == 4 && zip(times, times.dropFirst()).allSatisfy { $0 < $1 }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                PlayerLayerView(player: player)
                SkeletonOverlay(pose: BodyPose.at(time, in: poses, maxGap: 0.12), imageSize: imageSize, fit: .fit,
                                boneColor: .cyan)
            }
            .frame(minHeight: 300, maxHeight: .infinity)
            .clipped()

            VStack(spacing: 12) {
                timeline
                HStack(spacing: 28) {
                    Button { step(-1) } label: { Image(systemName: "backward.frame.fill") }
                        .accessibilityLabel(L("Back one frame", "后退一帧"))
                    Text(String(format: "%.2fs", time)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    Button { step(1) } label: { Image(systemName: "forward.frame.fill") }
                        .accessibilityLabel(L("Forward one frame", "前进一帧"))
                }
                .font(.title2)
                HStack(spacing: 8) {
                    ForEach(Self.anchors) { p in markButton(p) }
                }
                .padding(.horizontal)
                Text(inOrder || marks.count < 4
                     ? L("Scrub to each moment and tap its button. Tap a set one to jump back to it; hold to set it again.",
                         "拖到每个时刻，点对应的按钮。已设好的点一下会跳回去，长按重新设定。")
                     : L("They must go in order: address → top → impact → finish.",
                         "顺序要是：准备 → 顶点 → 击球 → 收杆。"))
                    .font(.footnote)
                    .foregroundStyle(inOrder || marks.count < 4 ? Color.secondary : Color.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding(.vertical, 12)
            .background(Color(uiColor: .systemBackground))
        }
        .background(Color.black)
        .navigationTitle(pro.info.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L("Save", "保存")) { save() }.disabled(!inOrder)
            }
        }
        .task {
            if let info = await VideoInfo.load(pro.recording.videoURL) {
                imageSize = info.size
                duration = info.duration
            }
            if let track = try? await AVURLAsset(url: pro.recording.videoURL).loadTracks(withMediaType: .video).first,
               let fps = try? await track.load(.nominalFrameRate), fps > 0 {
                frameStep = 1 / Double(fps)
            }
            seek(marks[.p4] ?? marks[.p1] ?? 0)
        }
        .preferredColorScheme(.dark)
    }

    private var timeline: some View {
        VStack(spacing: 2) {
            GeometryReader { geo in
                let inset: CGFloat = 14, width = max(geo.size.width - inset * 2, 1)
                ForEach(Self.anchors) { p in
                    if let t = marks[p], duration > 0 {
                        Text(p.label)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.yellow)
                            .position(x: inset + width * CGFloat(t / duration), y: geo.size.height / 2)
                    }
                }
            }
            .frame(height: 12)
            Slider(value: Binding(get: { time }, set: { seek($0) }), in: 0...max(duration, 0.01))
        }
        .padding(.horizontal)
    }

    private func markButton(_ p: PPosition) -> some View {
        let set = marks[p] != nil
        return VStack(spacing: 2) {
            Text(p.short(language)).font(.subheadline.weight(.semibold))
            Text(marks[p].map { String(format: "%.2fs", $0) } ?? L("Not set", "未设"))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(set ? Color.primary : Color.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(set ? Color.accentColor.opacity(0.25) : Color(uiColor: .tertiarySystemFill),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if let t = marks[p] { seek(t) } else { marks[p] = time }
        }
        .onLongPressGesture { marks[p] = time }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(p.short(language)), \(marks[p].map { String(format: "%.2f", $0) } ?? L("not set", "未设"))")
        .accessibilityHint(set ? L("Jumps to it. Hold to set it here.", "跳过去。长按设为当前时间。")
                               : L("Sets it to this moment.", "设为当前时间。"))
    }

    private func seek(_ t: Double) {
        time = min(max(0, t), max(duration, t))
        seeker.seek(to: time)
    }

    private func step(_ frames: Int) {
        seek(time + Double(frames) * frameStep)
    }

    private func save() {
        let aspect = imageSize.height > 0 ? imageSize.width / imageSize.height : 9.0 / 16.0
        let handedness = pro.info.handedness ?? found?.handedness ?? .right
        // Positions the finder got right are kept when the anchors did not move.
        let unchanged = found.map { a in Self.anchors.allSatisfy { a.mark($0)?.time == marks[$0] } } ?? false
        if !unchanged, let manual = ProSwingFinder.manual(poses, aspect: aspect, handedness: handedness, times: marks) {
            var analyses = pro.recording.loadAnalyses()
            if analyses.indices.contains(pro.info.swing) {
                analyses[pro.info.swing] = manual
            } else {
                analyses = [manual]
                var copy = pro
                copy.info.swing = 0
                copy.save()
            }
            pro.recording.save(analyses: analyses)
        }
        onSave()
        dismiss()
    }
}
