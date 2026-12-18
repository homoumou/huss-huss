import CoreMedia
import ImageIO
import Vision

/// Runs Apple's on-device 2D body pose model on camera or video frames.
/// Use one instance per stream, from one queue.
final class PoseEstimator {
    private let request = VNDetectHumanBodyPoseRequest()
    /// Joints below this confidence are dropped.
    var minimumConfidence: Float = 0.3

    /// Where the golfer was last seen, so a neighbour on the range does not
    /// take over the tracking.
    private var lastCenter: CGPoint?
    private var lastSeen: TimeInterval = -.infinity

    private static let jointMap: [VNHumanBodyPoseObservation.JointName: Joint] = [
        .nose: .nose, .leftEye: .leftEye, .rightEye: .rightEye,
        .leftEar: .leftEar, .rightEar: .rightEar, .neck: .neck,
        .leftShoulder: .leftShoulder, .rightShoulder: .rightShoulder,
        .leftElbow: .leftElbow, .rightElbow: .rightElbow,
        .leftWrist: .leftWrist, .rightWrist: .rightWrist, .root: .root,
        .leftHip: .leftHip, .rightHip: .rightHip,
        .leftKnee: .leftKnee, .rightKnee: .rightKnee,
        .leftAnkle: .leftAnkle, .rightAnkle: .rightAnkle,
    ]

    /// Expects a buffer that is already upright (the capture connection is
    /// rotated to portrait), so the orientation is `.up`.
    func estimate(_ sampleBuffer: CMSampleBuffer, time: TimeInterval) -> BodyPose? {
        run(VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: .up, options: [:]), time: time)
    }

    /// For video frames: `orientation` turns the stored frame upright, and the
    /// returned points are in the upright image.
    func estimate(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, time: TimeInterval) -> BodyPose? {
        run(VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:]), time: time)
    }

    /// Forget the locked golfer (after switching cameras).
    func reset() {
        lastCenter = nil
        lastSeen = -.infinity
    }

    /// Frames Vision could not run on at all (not frames with nobody in them).
    /// The Simulator has no body model, so there every frame fails.
    private(set) var failedFrames = 0

    private func run(_ handler: VNImageRequestHandler, time: TimeInterval) -> BodyPose? {
        do {
            try handler.perform([request])
        } catch {
            failedFrames += 1
            return nil
        }
        let people = (request.results ?? []).compactMap { pose(from: $0, time: time) }
        let recent = time - lastSeen < 1.5 ? lastCenter : nil
        guard let golfer = Self.pickGolfer(people, near: recent) else { return nil }
        lastCenter = Self.center(of: golfer)
        lastSeen = time
        return golfer
    }

    private func pose(from observation: VNHumanBodyPoseObservation, time: TimeInterval) -> BodyPose? {
        guard let points = try? observation.recognizedPoints(.all) else { return nil }
        var joints: [Joint: CGPoint] = [:]
        var confidence: [Joint: Float] = [:]
        for (name, point) in points {
            guard let joint = Self.jointMap[name], point.confidence >= minimumConfidence else { continue }
            // Vision uses a bottom-left origin; flip to top-left.
            joints[joint] = CGPoint(x: point.location.x, y: 1 - point.location.y)
            confidence[joint] = point.confidence
        }
        return joints.isEmpty ? nil : BodyPose(time: time, joints: joints, confidence: confidence)
    }

    /// The person nearest where the golfer just was, else the biggest person
    /// in frame (the one closest to the camera).
    static func pickGolfer(_ people: [BodyPose], near last: CGPoint?) -> BodyPose? {
        guard people.count > 1 else { return people.first }
        if let last {
            let nearest = people.min { distance(center(of: $0), last) < distance(center(of: $1), last) }
            if let nearest, distance(center(of: nearest), last) < 0.25 { return nearest }
        }
        return people.max { size(of: $0) < size(of: $1) }
    }

    static func center(of pose: BodyPose) -> CGPoint {
        if let root = pose.point(.root) { return root }
        if let neck = pose.point(.neck) { return neck }
        let points = Array(pose.joints.values)
        let n = CGFloat(max(points.count, 1))
        return CGPoint(x: points.map(\.x).reduce(0, +) / n, y: points.map(\.y).reduce(0, +) / n)
    }

    static func size(of pose: BodyPose) -> CGFloat {
        let ys = pose.joints.values.map(\.y)
        return (ys.max() ?? 0) - (ys.min() ?? 0)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
