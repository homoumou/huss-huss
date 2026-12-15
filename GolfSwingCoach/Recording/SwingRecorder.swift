import AVFoundation
import CoreMedia

/// A saved swing: the video plus the poses detected while it was recorded.
struct Recording: Identifiable, Hashable {
    let videoURL: URL
    var id: URL { videoURL }
    var posesURL: URL { videoURL.deletingPathExtension().appendingPathExtension("poses.json") }
    var date: Date {
        (try? videoURL.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    static var directory: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Swings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func all() -> [Recording] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { $0.pathExtension == "mov" }
            .map(Recording.init(videoURL:))
            .sorted { $0.date > $1.date }
    }

    func loadPoses() -> [BodyPose] {
        guard let data = try? Data(contentsOf: posesURL) else { return [] }
        return (try? JSONDecoder().decode([BodyPose].self, from: data)) ?? []
    }

    func delete() {
        try? FileManager.default.removeItem(at: videoURL)
        try? FileManager.default.removeItem(at: posesURL)
    }
}

/// Writes camera frames to a .mov at full frame rate, keeping original
/// timestamps so slow playback is true slow motion. Use from one queue only.
final class SwingRecorder {
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var startTime: CMTime?
    private var poses: [BodyPose] = []
    private var url: URL?

    var isRecording: Bool { url != nil }

    func start() throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = Recording.directory.appendingPathComponent("swing_\(formatter.string(from: Date())).mov")
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input = nil
        startTime = nil
        poses = []
        self.url = url
    }

    func append(_ sampleBuffer: CMSampleBuffer) {
        guard let writer, isRecording else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        if input == nil {
            // Create the input from the first frame so size matches the camera.
            guard let format = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
            let dims = CMVideoFormatDescriptionGetDimensions(format)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: Int(dims.width),
                AVVideoHeightKey: Int(dims.height),
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { return }
            writer.add(input)
            self.input = input
            guard writer.startWriting() else { return }
            writer.startSession(atSourceTime: pts)
            startTime = pts
        }

        if let input, input.isReadyForMoreMediaData {
            input.append(sampleBuffer)
        }
    }

    /// Stores a pose with its time relative to the start of the video.
    func append(pose: BodyPose, at pts: CMTime) {
        guard isRecording, let startTime, pts >= startTime else { return }
        var pose = pose
        pose.time = CMTimeGetSeconds(CMTimeSubtract(pts, startTime))
        poses.append(pose)
    }

    func stop(completion: @escaping (Recording?) -> Void) {
        guard let writer, let url else { return completion(nil) }
        let poses = self.poses
        self.writer = nil
        self.input = nil
        self.url = nil

        guard writer.status == .writing else {
            writer.cancelWriting()
            return completion(nil)
        }
        writer.finishWriting {
            let recording = Recording(videoURL: url)
            if let data = try? JSONEncoder().encode(poses) {
                try? data.write(to: recording.posesURL)
            }
            completion(writer.status == .completed ? recording : nil)
        }
    }
}
