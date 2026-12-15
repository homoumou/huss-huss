import CoreMedia
import Vision

/// Runs Apple's on-device 2D body pose model on camera frames.
final class PoseEstimator {
    private let request = VNDetectHumanBodyPoseRequest()
    /// Joints below this confidence are dropped.
    var minimumConfidence: Float = 0.3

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
        let handler = VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        // Pick the most confident person in frame (the golfer).
        guard let observation = request.results?.max(by: { $0.confidence < $1.confidence }),
              let points = try? observation.recognizedPoints(.all) else { return nil }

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
}
