import SwiftUI

/// Small readout of tracking rate and a few body angles.
struct MetricsHUD: View {
    let pose: BodyPose?
    let imageSize: CGSize
    let handedness: Handedness
    let captureFPS: Double
    let poseFPS: Double

    var body: some View {
        let aspect = imageSize.height > 0 ? imageSize.width / imageSize.height : 9.0 / 16.0
        let metrics = pose.map { SwingMetrics(pose: $0, handedness: handedness, aspect: aspect) }

        VStack(alignment: .leading, spacing: 2) {
            Text("Camera \(Int(captureFPS.rounded())) fps · Pose \(Int(poseFPS.rounded())) fps")
            Text(pose == nil ? "No golfer detected" : "Joints \(pose?.joints.count ?? 0)/19")
            row("Spine tilt", metrics?.spineTilt)
            row("Lead arm", metrics?.leadArmAngle)
            row("Lead elbow", metrics?.leadElbowBend)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.white)
        .padding(8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }

    private func row(_ label: String, _ value: Double?) -> Text {
        Text("\(label): ") + Text(value.map { String(format: "%.0f°", $0) } ?? "–")
    }
}
