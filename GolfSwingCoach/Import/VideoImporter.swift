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

        let result: Result
        do {
            result = try await Self.analyze(url: destination, handedness: handedness, angleSetting: angleSetting,
                                            mode: mode) {
                value in Task { @MainActor in self.progress = value }
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        recording.save(poses: result.poses)
        recording.save(analyses: Self.swings(in: result, handedness: handedness, angleSetting: angleSetting,
                                             mode: mode))
        return recording
    }

    /// The swings in an imported video of yours: those the live detector
    /// finds, else those the pro-clip finder finds. The live detector wants a
    /// real-time swing from a still address; the finder also copes with slow
    /// motion, no still address and cuts, so a slowed-down or trimmed video
    /// of yours is found too.
    nonisolated static func swings(in result: Result, handedness: Handedness, angleSetting: CameraAngleSetting,
                                   mode: TrainingMode = .fullSwing) -> [SwingAnalysis] {
        if !result.analyses.isEmpty { return result.analyses }
        return ProSwingFinder.analyses(result.poses, aspect: result.aspect, handedness: handedness,
                                       angleSetting: angleSetting, mode: mode)
    }

    struct Result {
        var poses: [BodyPose]
        var analyses: [SwingAnalysis]
        /// Upright image width ÷ height.
        var aspect: CGFloat = 9.0 / 16.0
    }

    /// Imports a pro's swing to compare against (Settings' handedness is
    /// yours, so the pro's is asked separately). Found by the pro-clip finder,
    /// which copes with slow motion and no still address; a clip with no
    /// swing found is still saved, to be marked by hand.
    func runPro(_ item: PhotosPickerItem, name: String, handedness: Handedness) async -> ProReference? {
        progress = 0
        defer { progress = nil }
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                throw ImportError.unreadable
            }
            return try await importPro(at: movie.url, name: name, handedness: handedness)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func importPro(at source: URL, name: String, handedness: Handedness) async throws -> ProReference {
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased()
        let destination = ProReference.directory.appendingPathComponent("pro_\(UUID().uuidString).\(ext)")
        try FileManager.default.copyItem(at: source, to: destination)
        let recording = Recording(videoURL: destination)
        let result: Result
        do {
            result = try await Self.analyze(url: destination, handedness: handedness, angleSetting: .auto) {
                value in Task { @MainActor in self.progress = value }
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        var swings = ProSwingFinder.analyses(result.poses, aspect: result.aspect, handedness: handedness)
        if swings.isEmpty { swings = result.analyses }
        recording.save(poses: result.poses)
        recording.save(analyses: swings)
        let pro = ProReference(recording: recording, info: .init(name: name, handedness: handedness))
        pro.save()
        return pro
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
        var frameCount = 0

        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            frameCount += 1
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
        if let problem = Self.problem(frames: frameCount, failed: estimator.failedFrames, poses: poses.count) {
            throw problem
        }

        return Result(poses: poses, analyses: analyses, aspect: aspect)
    }

    /// Why a video gave nothing to work with, if it didn't: body tracking
    /// could not run at all (the Simulator has no body model), or nobody was
    /// seen in any frame. Saying so beats a silent "no swing found".
    nonisolated static func problem(frames: Int, failed: Int, poses: Int) -> ImportError? {
        guard poses == 0, frames > 0 else { return nil }
        return failed >= frames / 2 ? .noBodyTracking : .nobodySeen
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

    enum ImportError: LocalizedError, Equatable {
        case unreadable, noVideo, noBodyTracking, nobodySeen

        var errorDescription: String? {
            let zh = UserDefaults.standard.string(forKey: "coachLanguage") == CoachLanguage.zh.rawValue
            switch self {
            case .unreadable: return zh ? "读不了这个视频。" : "Couldn't read that video."
            case .noVideo: return zh ? "这个文件里没有视频。" : "That file has no video track."
            case .noBodyTracking:
                return zh ? "这台设备上用不了身体识别（模拟器没有这个模型），请在 iPhone 上导入。"
                    : "Body tracking isn't available on this device (the Simulator has no body model). Import on an iPhone."
            case .nobodySeen:
                return zh ? "视频里没识别到人。整个人（头到脚）要在画面里，不要太小。"
                    : "No one was found in the video. The whole golfer, head to feet, should be in the picture and not too small."
            }
        }
    }
}
