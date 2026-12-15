import AVFoundation
import Combine
import CoreMedia

/// Owns the capture session, feeds frames to pose estimation and the
/// recorder, and publishes results to the UI on the main thread.
final class CameraManager: NSObject, ObservableObject {
    enum Status: Equatable {
        case idle, running, denied, failed(String)
    }

    let session = AVCaptureSession()

    @Published private(set) var status: Status = .idle
    @Published private(set) var pose: BodyPose?
    /// Upright pixel size of the frames (portrait, e.g. 1080x1920).
    @Published private(set) var imageSize = CGSize(width: 1080, height: 1920)
    @Published private(set) var captureFPS: Double = 0
    @Published private(set) var poseFPS: Double = 0
    @Published private(set) var isRecording = false
    @Published private(set) var lastRecording: Recording?

    /// Highest frame rate we will ask the camera for. 120 gives Vision time to
    /// keep up on recent iPhones; 240 is possible for recording-only use.
    var targetFrameRate: Double = 120

    private let sessionQueue = DispatchQueue(label: "camera.session")
    private let videoQueue = DispatchQueue(label: "camera.video", qos: .userInitiated)
    private let poseQueue = DispatchQueue(label: "camera.pose", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let estimator = PoseEstimator()
    private let recorder = SwingRecorder()

    // Touched only on videoQueue.
    private var poseBusy = false
    private var history = PoseBuffer(capacity: 600)
    private var firstFrameTime: CMTime?
    private var frameCounter = RateCounter()
    private var poseCounter = RateCounter()

    // MARK: Lifecycle

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            sessionQueue.async { self.configureAndRun() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                if granted {
                    self.sessionQueue.async { self.configureAndRun() }
                } else {
                    self.publish { $0.status = .denied }
                }
            }
        default:
            status = .denied
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configureAndRun() {
        if session.inputs.isEmpty {
            do {
                try configure()
            } catch {
                publish { $0.status = .failed(error.localizedDescription) }
                return
            }
        }
        if !session.isRunning { session.startRunning() }
        publish { $0.status = .running }
    }

    private func configure() throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CameraError.noCamera
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
        session.addInput(input)

        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(videoOutput) else { throw CameraError.cannotAddOutput }
        session.addOutput(videoOutput)

        // Rotate buffers to portrait so Vision and the recorder see an upright image.
        if let connection = videoOutput.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }

        try configureFrameRate(device)
    }

    /// Picks the 1080p (or 720p) format that supports the target frame rate.
    private func configureFrameRate(_ device: AVCaptureDevice) throws {
        func supports(_ format: AVCaptureDevice.Format, height: Int32) -> Bool {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return dims.height == height
                && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= targetFrameRate }
        }
        let format = device.formats.last(where: { supports($0, height: 1080) })
            ?? device.formats.last(where: { supports($0, height: 720) })

        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if let format {
            device.activeFormat = format
            let duration = CMTime(value: 1, timescale: CMTimeScale(targetFrameRate))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
        // Otherwise keep the default format (usually 30 fps).
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
    }

    // MARK: Recording

    func toggleRecording() {
        videoQueue.async {
            if self.recorder.isRecording {
                self.recorder.stop { recording in
                    self.publish {
                        $0.isRecording = false
                        if let recording { $0.lastRecording = recording }
                    }
                }
            } else {
                do {
                    try self.recorder.start()
                    self.publish { $0.isRecording = true }
                } catch {
                    self.publish { $0.status = .failed("Recording failed: \(error.localizedDescription)") }
                }
            }
        }
    }

    /// Most recent poses, oldest first. Calls back on the main thread.
    func recentPoses(_ completion: @escaping ([BodyPose]) -> Void) {
        videoQueue.async {
            let poses = self.history.poses
            DispatchQueue.main.async { completion(poses) }
        }
    }

    // MARK: Helpers

    private func publish(_ change: @escaping (CameraManager) -> Void) {
        DispatchQueue.main.async { change(self) }
    }
}

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if firstFrameTime == nil {
            firstFrameTime = pts
            if let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
                let size = CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
                publish { $0.imageSize = size }
            }
        }
        let time = CMTimeGetSeconds(CMTimeSubtract(pts, firstFrameTime ?? pts))

        recorder.append(sampleBuffer)

        if let fps = frameCounter.tick(time) { publish { $0.captureFPS = fps } }

        // Vision is slower than the camera at high frame rates: analyse the
        // newest frame whenever the previous one is done, skip the rest.
        guard !poseBusy else { return }
        poseBusy = true
        poseQueue.async {
            let pose = self.estimator.estimate(sampleBuffer, time: time)
            self.videoQueue.async {
                self.poseBusy = false
                if let pose {
                    self.history.append(pose)
                    self.recorder.append(pose: pose, at: pts)
                }
                let rate = self.poseCounter.tick(time)
                self.publish {
                    $0.pose = pose
                    if let rate { $0.poseFPS = rate }
                }
            }
        }
    }
}

enum CameraError: LocalizedError {
    case noCamera, cannotAddInput, cannotAddOutput

    var errorDescription: String? {
        switch self {
        case .noCamera: return "No back camera found."
        case .cannotAddInput: return "Could not use the camera."
        case .cannotAddOutput: return "Could not read camera frames."
        }
    }
}

/// Counts events and reports a rate about once a second.
struct RateCounter {
    private var windowStart: TimeInterval?
    private var count = 0

    mutating func tick(_ time: TimeInterval) -> Double? {
        guard let start = windowStart else {
            windowStart = time
            return nil
        }
        count += 1
        let elapsed = time - start
        guard elapsed >= 1 else { return nil }
        let rate = Double(count) / elapsed
        windowStart = time
        count = 0
        return rate
    }
}
