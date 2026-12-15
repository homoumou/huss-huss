import SwiftUI

/// How the image is fitted into the view, so joints line up with the video.
enum ContentFit {
    case fill, fit
}

/// Maps a normalized image point into view coordinates.
func mapToView(_ p: CGPoint, imageSize: CGSize, viewSize: CGSize, fit: ContentFit) -> CGPoint {
    guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
    let sx = viewSize.width / imageSize.width
    let sy = viewSize.height / imageSize.height
    let scale = fit == .fill ? max(sx, sy) : min(sx, sy)
    let shown = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    let origin = CGPoint(x: (viewSize.width - shown.width) / 2, y: (viewSize.height - shown.height) / 2)
    return CGPoint(x: origin.x + p.x * shown.width, y: origin.y + p.y * shown.height)
}

/// Draws the tracked skeleton, with the hands highlighted (club grip proxy).
struct SkeletonOverlay: View {
    let pose: BodyPose?
    let imageSize: CGSize
    var fit: ContentFit = .fill
    /// Optional trail of recent hand positions, to see the swing arc.
    var handTrail: [CGPoint] = []

    var body: some View {
        Canvas { context, size in
            func map(_ p: CGPoint) -> CGPoint {
                mapToView(p, imageSize: imageSize, viewSize: size, fit: fit)
            }

            if handTrail.count > 1 {
                var trail = Path()
                trail.move(to: map(handTrail[0]))
                for p in handTrail.dropFirst() { trail.addLine(to: map(p)) }
                context.stroke(trail, with: .color(.yellow.opacity(0.7)), lineWidth: 3)
            }

            guard let pose else { return }
            var bones = Path()
            for (a, b) in Skeleton.bones {
                guard let pa = pose.point(a), let pb = pose.point(b) else { continue }
                bones.move(to: map(pa))
                bones.addLine(to: map(pb))
            }
            context.stroke(bones, with: .color(.green), style: StrokeStyle(lineWidth: 4, lineCap: .round))

            for (joint, point) in pose.joints {
                let c = map(point)
                let r: CGFloat = (joint == .leftWrist || joint == .rightWrist) ? 7 : 4
                let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                context.fill(dot, with: .color(r > 4 ? .yellow : .white))
            }
        }
        .allowsHitTesting(false)
    }
}
