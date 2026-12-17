import AVFoundation
import CoreMedia

/// A saved swing: the video, the poses detected in it, and its analysis.
struct Recording: Identifiable, Hashable {
    let videoURL: URL
    var id: URL { videoURL }
    var posesURL: URL { videoURL.deletingPathExtension().appendingPathExtension("poses.json") }
    var analysisURL: URL { videoURL.deletingPathExtension().appendingPathExtension("analysis.json") }
    var date: Date {
        (try? videoURL.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }
    /// Recorded live by the coach (as opposed to imported from Photos).
    var isAutoSaved: Bool { videoURL.lastPathComponent.hasPrefix("swing_") }

    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    static var directory: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Swings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func all() -> [Recording] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { videoExtensions.contains($0.pathExtension.lowercased()) }
            .map(Recording.init(videoURL:))
            .sorted { $0.date > $1.date }
    }

    /// Deletes the oldest auto-saved swings beyond `count`. Imports are kept.
    static func prune(keeping count: Int) {
        for recording in all().filter(\.isAutoSaved).dropFirst(count) { recording.delete() }
    }

    func loadPoses() -> [BodyPose] {
        guard let data = try? Data(contentsOf: posesURL) else { return [] }
        return (try? JSONDecoder().decode([BodyPose].self, from: data)) ?? []
    }

    func loadAnalyses() -> [SwingAnalysis] {
        guard let data = try? Data(contentsOf: analysisURL) else { return [] }
        return (try? JSONDecoder().decode([SwingAnalysis].self, from: data)) ?? []
    }

    func save(poses: [BodyPose]) {
        if let data = try? JSONEncoder().encode(poses) { try? data.write(to: posesURL) }
    }

    func save(analyses: [SwingAnalysis]) {
        if let data = try? JSONEncoder().encode(analyses) { try? data.write(to: analysisURL) }
    }

    func delete() {
        try? FileManager.default.removeItem(at: videoURL)
        try? FileManager.default.removeItem(at: posesURL)
        try? FileManager.default.removeItem(at: analysisURL)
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
    /// Presentation time of the first frame in the file.
    var startPTS: CMTime? { startTime }

    func start() throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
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

    /// Finishes the file and saves the poses and any analyses (times already in
    /// video time). Calls back on a background queue.
    func stop(analyses: [SwingAnalysis] = [], completion: @escaping (Recording?) -> Void) {
        guard let writer, let url else { return completion(nil) }
        let poses = self.poses
        reset()

        guard writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            return completion(nil)
        }
        writer.finishWriting {
            let recording = Recording(videoURL: url)
            recording.save(poses: poses)
            if !analyses.isEmpty { recording.save(analyses: analyses) }
            completion(writer.status == .completed ? recording : nil)
        }
    }

    /// Throws the clip away (no swing happened).
    func cancel() {
        guard let writer, let url else { return }
        reset()
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
    }

    private func reset() {
        writer = nil
        input = nil
        url = nil
        startTime = nil
        poses = []
    }
}
