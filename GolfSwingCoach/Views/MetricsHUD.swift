import SwiftUI

/// Small readout of tracking rate and a few body angles (Settings > Show tracking details).
struct MetricsHUD: View {
    let pose: BodyPose?
    let imageSize: CGSize
    let handedness: Handedness
    let captureFPS: Double
    let poseFPS: Double
    var language: CoachLanguage = .en

    var body: some View {
        let L = Loc(lang: language)
        let aspect = imageSize.height > 0 ? imageSize.width / imageSize.height : 9.0 / 16.0
        let metrics = pose.map { SwingMetrics(pose: $0, handedness: handedness, aspect: aspect) }

        VStack(alignment: .leading, spacing: 2) {
            if captureFPS > 0 || poseFPS > 0 {
                Text(L("Camera", "相机") + " \(Int(captureFPS.rounded())) fps · " + L("Pose", "姿态")
                     + " \(Int(poseFPS.rounded())) fps")
            }
            Text(pose == nil ? L("No golfer detected", "未检测到球手")
                 : L("Joints", "关节") + " \(pose?.joints.count ?? 0)/19")
            row(L("Spine tilt", "脊柱倾角"), metrics?.spineTilt)
            row(L("Lead arm", "前臂角度"), metrics?.leadArmAngle)
            row(L("Lead elbow", "前肘角度"), metrics?.leadElbowBend)
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.white)
        .padding(8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ label: String, _ value: Double?) -> Text {
        Text("\(label): ") + Text(value.map { String(format: "%.0f°", $0) } ?? "–")
    }
}
