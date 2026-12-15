import AVFoundation
import SwiftUI

/// Plays a recorded swing with its pose track, in slow motion and frame by frame.
@MainActor
final class ReplayModel: ObservableObject {
    nonisolated let player: AVPlayer
    let poses: [BodyPose]
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var imageSize = CGSize(width: 1080, height: 1920)
    @Published var isPlaying = false
    @Published var rate: Float = 0.25

    nonisolated(unsafe) private var observer: Any?
    private var frameDuration = 1.0 / 120

    init(recording: Recording) {
        player = AVPlayer(url: recording.videoURL)
        poses = recording.loadPoses().sorted { $0.time < $1.time }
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
            if let size = try? await track.load(.naturalSize) { imageSize = size }
            if let fps = try? await track.load(.nominalFrameRate), fps > 0 { frameDuration = 1 / Double(fps) }
        }
    }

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

    /// Hand positions up to the current time, to show the swing path so far.
    var handTrail: [CGPoint] {
        let now = currentTime
        return poses.filter { $0.time <= now }.compactMap(\.hands)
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
}

struct ReplayView: View {
    @StateObject private var model: ReplayModel
    let handedness: Handedness

    init(recording: Recording, handedness: Handedness) {
        _model = StateObject(wrappedValue: ReplayModel(recording: recording))
        self.handedness = handedness
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .topLeading) {
                PlayerLayerView(player: model.player)
                SkeletonOverlay(pose: model.currentPose, imageSize: model.imageSize, fit: .fit,
                                handTrail: model.handTrail)
                MetricsHUD(pose: model.currentPose, imageSize: model.imageSize, handedness: handedness,
                           captureFPS: 0, poseFPS: 0)
                    .padding(8)
            }

            Slider(value: Binding(get: { model.currentTime }, set: { model.seek(to: $0) }),
                   in: 0...max(model.duration, 0.01))
                .padding(.horizontal)

            HStack(spacing: 24) {
                Button { model.step(frames: -1) } label: { Image(systemName: "backward.frame.fill") }
                Button { model.togglePlay() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.title)
                }
                Button { model.step(frames: 1) } label: { Image(systemName: "forward.frame.fill") }
            }
            .font(.title2)

            Picker("Speed", selection: Binding(get: { model.rate }, set: { model.setRate($0) })) {
                Text("1/8×").tag(Float(0.125))
                Text("1/4×").tag(Float(0.25))
                Text("1/2×").tag(Float(0.5))
                Text("1×").tag(Float(1))
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
        }
        .padding(.bottom)
        .background(Color.black)
        .navigationTitle("Replay")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onDisappear { model.player.pause() }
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
