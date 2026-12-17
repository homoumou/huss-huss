import AVFoundation
import CoreTransferable
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A movie picked in Photos, copied to a temporary file.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// Analyses a swing video from Photos with the same detector and checks as
/// the live coach, and saves it as a recording. Also how the pipeline is
/// tested in the Simulator, where there is no camera.
@MainActor
final class VideoImporter: ObservableObject {
    /// 0...1 while working, nil when idle.
    @Published private(set) var progress: Double?
    @Published var errorMessage: String?

    func run(_ item: PhotosPickerItem, handedness: Handedness, angleSetting: CameraAngleSetting,
             mode: TrainingMode = .fullSwing) async -> Recording? {
        progress = 0
        defer { progress = nil }
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                throw ImportError.unreadable
            }
            return try await importMovie(at: movie.url, handedness: handedness, angleSetting: angleSetting, mode: mode)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func importMovie(at source: URL, handedness: Handedness, angleSetting: CameraAngleSetting,
                     mode: TrainingMode = .fullSwing) async throws -> Recording {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased()
        let destination = Recording.directory
            .appendingPathComponent("import_\(formatter.string(from: Date())).\(ext)")
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: source, to: destination)
        let recording = Recording(videoURL: destination)

        let result = try await Self.analyze(url: destination, handedness: handedness, angleSetting: angleSetting,
                                            mode: mode) {
            value in Task { @MainActor in self.progress = value }
        }
        recording.save(poses: result.poses)
        recording.save(analyses: result.analyses)
        return recording
    }

    struct Result {
        var poses: [BodyPose]
        var analyses: [SwingAnalysis]
    }

    /// Reads every frame, runs pose estimation and the swing detector.
    nonisolated static func analyze(url: URL, handedness: Handedness, angleSetting: CameraAngleSetting,
                                    mode: TrainingMode = .fullSwing,
                                    progress: @escaping @Sendable (Double) -> Void) async throws -> Result {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ImportError.noVideo }
        let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
        let duration = try await asset.load(.duration).seconds
        let orientation = Self.orientation(for: transform)
        let upright = [.left, .right].contains(orientation)
            ? CGSize(width: natural.height, height: natural.width) : natural
        let aspect = upright.height > 0 ? upright.width / upright.height : 9.0 / 16.0

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ImportError.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ImportError.unreadable }

        let estimator = PoseEstimator()
        var detector = SwingDetector(aspect: aspect, thresholds: mode.detectorThresholds, timing: mode.timing)
        var poses: [BodyPose] = []
        var analyses: [SwingAnalysis] = []
        var frames = FrameRing()
        var lastReport = 0.0

        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let (found, luma) = autoreleasepool {
                (estimator.estimate(pixelBuffer: pixels, orientation: orientation, time: time),
                 LumaFrame(pixelBuffer: pixels, orientation: orientation, time: time,
                           ballChannel: detector.phase != .swinging))
            }
            var pose = found
            pose?.grip = mode.grip
            if let pose { poses.append(pose) }
            if let luma {
                frames.append(luma)
                if detector.phase == .address { frames.addressFrame = luma }
            }
            for event in detector.process(pose, time: time) {
                if case let .swingFinished(capture, positions) = event {
                    analyses.append(SwingAnalyzer.analyze(capture, positions: positions, handedness: handedness,
                                                          angleSetting: angleSetting, mode: mode, frames: frames,
                                                          previous: analyses.last))
                }
            }
            if duration > 0, time - lastReport > 0.1 {
                lastReport = time
                progress(min(1, time / duration))
            }
        }
        if reader.status == .failed { throw reader.error ?? ImportError.unreadable }

        return Result(poses: poses, analyses: analyses)
    }

    /// The orientation that turns the stored frames upright.
    nonisolated static func orientation(for t: CGAffineTransform) -> CGImagePropertyOrientation {
        switch Int((atan2(t.b, t.a) * 180 / .pi).rounded()) {
        case 90: return .right
        case -90: return .left
        case 180, -180: return .down
        default: return .up
        }
    }

    enum ImportError: LocalizedError {
        case unreadable, noVideo

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Couldn't read that video."
            case .noVideo: return "That file has no video track."
            }
        }
    }
}
