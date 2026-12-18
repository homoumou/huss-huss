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

/// Maps a view point back to a normalized image point (the inverse of `mapToView`).
func mapFromView(_ p: CGPoint, imageSize: CGSize, viewSize: CGSize, fit: ContentFit) -> CGPoint {
    guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
    let sx = viewSize.width / imageSize.width
    let sy = viewSize.height / imageSize.height
    let scale = fit == .fill ? max(sx, sy) : min(sx, sy)
    let shown = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    let origin = CGPoint(x: (viewSize.width - shown.width) / 2, y: (viewSize.height - shown.height) / 2)
    return CGPoint(x: (p.x - origin.x) / shown.width, y: (p.y - origin.y) / shown.height)
}

/// A checkpoint line drawn over the video (normalized image coordinates).
struct OverlayLine {
    enum Shape {
        /// Vertical line at x, from `fromY` up to the top of the image.
        case vertical(x: CGFloat, fromY: CGFloat)
        case horizontal(y: CGFloat)
        /// From a point, through another, on to the edge of the image.
        case ray(from: CGPoint, through: CGPoint)
        case segment(from: CGPoint, to: CGPoint)
        /// A closed outline through the points, lightly filled.
        case polygon([CGPoint])
        /// A rectangle outline (the head box).
        case box(CGRect)
    }

    var shape: Shape
    var color: Color
    var dashed = false
    var width: CGFloat = 1.5

    /// Line along the spine (root up through the neck), drawn on the current
    /// pose. At P2 the clubface should be parallel to it (checked by eye: the
    /// club is not tracked yet).
    static func spine(_ pose: BodyPose?) -> OverlayLine? {
        guard let root = pose?.point(.root), let neck = pose?.point(.neck) else { return nil }
        let top = CGPoint(x: root.x + (neck.x - root.x) * 1.3, y: root.y + (neck.y - root.y) * 1.3)
        return OverlayLine(shape: .segment(from: root, to: top), color: .cyan, dashed: true)
    }

    /// The arm triangle at the top (from the reference video): the hands at the
    /// apex, a side down each arm to its elbow, and the base from elbow to elbow.
    /// The shape should stay whole: elbows about level, the trail elbow pointing
    /// down, the gap between the elbows kept rather than flying apart or folding.
    static func armTriangle(_ pose: BodyPose?) -> OverlayLine? {
        guard let pose, let hands = pose.hands,
              let left = pose.point(.leftElbow), let right = pose.point(.rightElbow) else { return nil }
        return OverlayLine(shape: .polygon([hands, left, right]), color: .cyan,
                           width: 2)
    }

    /// The lead arm at the top, extended past the shoulder, to compare with the
    /// green address shaft line: they should be parallel.
    static func leadArm(_ pose: BodyPose?, handedness: Handedness) -> OverlayLine? {
        guard let pose, let s = pose.point(handedness.leadShoulder),
              let w = pose.point(handedness.leadWrist) ?? pose.hands, w.y < s.y else { return nil }
        let end = CGPoint(x: s.x + (s.x - w.x) * 0.8, y: s.y + (s.y - w.y) * 0.8)
        return OverlayLine(shape: .segment(from: w, to: end), color: .yellow, width: 2)
    }

    /// The shoulder line at the top, from the lead shoulder through the trail
    /// shoulder and on as far as the hands: the lead arm should lie along it.
    static func shoulderLine(_ pose: BodyPose?, handedness: Handedness) -> OverlayLine? {
        guard let pose, let lead = pose.point(handedness.leadShoulder), let trail = pose.point(handedness.trailShoulder),
              let w = pose.point(handedness.leadWrist) ?? pose.hands else { return nil }
        let dx = trail.x - lead.x, dy = trail.y - lead.y
        let length = hypot(dx, dy), reach = hypot(w.x - lead.x, w.y - lead.y)
        guard length > 0.01 else { return nil }
        let k = max(1, reach / length) * 1.1
        return OverlayLine(shape: .segment(from: lead, to: CGPoint(x: lead.x + dx * k, y: lead.y + dy * k)),
                           color: .white, width: 2)
    }

    /// The room for the hands, down the line: an orange bar at knee height
    /// from the trail knee to the hands, and a white tick where the hands
    /// were at address (the same distance from the knee).
    static func gripKnee(_ pose: BodyPose?, analysis a: SwingAnalysis) -> [OverlayLine] {
        guard a.angle == .downTheLine, let pose, let hands = pose.hands,
              let knee = pose.point(a.handedness.trailKnee), let address = a.address,
              let start = SwingMetric.gripKneeGap(address, a), start > SwingMetric.minAddressGap else { return [] }
        let aspect = CGFloat(a.aspect), h = CGFloat(a.bodyHeight)
        let setupX = knee.x + CGFloat(start * a.towardBall) * h / aspect
        let tick = 0.015
        return [
            OverlayLine(shape: .segment(from: knee, to: CGPoint(x: hands.x, y: knee.y)), color: .orange, width: 3),
            OverlayLine(shape: .segment(from: CGPoint(x: setupX, y: knee.y - tick), to: CGPoint(x: setupX, y: knee.y + tick)),
                        color: .white, width: 2),
        ]
    }

    /// Live, the triangle shows only while the hands are up near the top
    /// (above the neck), so it does not clutter address and impact.
    static func liveArmTriangle(_ pose: BodyPose?) -> OverlayLine? {
        guard let pose, let hands = pose.hands, let neck = pose.point(.neck), hands.y < neck.y else { return nil }
        return armTriangle(pose)
    }

    /// The club shaft found in the picture, drawn like the tutor video: from the
    /// club head down through the hands to the ground at the ball's depth.
    static func shaft(_ reading: ShaftReading, analysis a: SwingAnalysis) -> OverlayLine {
        let aspect = CGFloat(a.aspect), h = CGFloat(a.bodyHeight)
        let head = reading.head ?? CGPoint(x: reading.grip.x + reading.direction.x * 0.45 * h / aspect,
                                           y: reading.grip.y + reading.direction.y * 0.45 * h)
        let ground = a.effectiveBall.flatMap { reading.groundPoint(atY: $0.y, aspect: aspect) }
            ?? CGPoint(x: reading.grip.x - reading.direction.x * 0.7 * h / aspect,
                       y: reading.grip.y - reading.direction.y * 0.7 * h)
        return OverlayLine(shape: .segment(from: head, to: ground), color: .orange)
    }

    /// The club at the top: from the hands up to the club head only.
    static func clubAtTop(_ reading: ShaftReading, analysis a: SwingAnalysis) -> OverlayLine {
        let aspect = CGFloat(a.aspect), h = CGFloat(a.bodyHeight)
        let head = reading.head ?? CGPoint(x: reading.grip.x + reading.direction.x * 0.3 * h / aspect,
                                           y: reading.grip.y + reading.direction.y * 0.3 * h)
        return OverlayLine(shape: .segment(from: reading.grip, to: head), color: .orange)
    }

    /// The trail forearm at the top, extended up and down, to compare with vertical.
    static func trailForearm(_ pose: BodyPose?, handedness: Handedness) -> OverlayLine? {
        guard let pose, let e = pose.point(handedness.trailElbow), let w = pose.point(handedness.trailWrist),
              e.y > w.y else { return nil }
        let a = CGPoint(x: w.x + (w.x - e.x) * 0.3, y: w.y + (w.y - e.y) * 0.3)
        let b = CGPoint(x: e.x + (e.x - w.x) * 0.3, y: e.y + (e.y - w.y) * 0.3)
        return OverlayLine(shape: .segment(from: a, to: b), color: .pink, width: 2)
    }

    /// The head box: yellow while the head stays in it, red once it has left
    /// before the release (P8). After the release the head may come up, so it
    /// goes back to yellow. Without a time (live), it is yellow throughout.
    static func headBox(_ box: HeadBox?, pose: BodyPose?, time: TimeInterval? = nil,
                        freeAfter: TimeInterval? = nil) -> OverlayLine? {
        guard let box else { return nil }
        var out = false
        if let time, let pose, time < (freeAfter ?? .infinity), box.contains(pose) == false { out = true }
        return OverlayLine(shape: .box(box.rect), color: out ? .red : .yellow, width: 2)
    }

    /// The checkpoint lines for a golfer's address pose.
    ///
    /// Down the line (from your reference image): the address shaft plane from
    /// the ball up through the hands (needs the ball), the vertical line up from
    /// the trail ankle (hands sit on it at the top), plus the hip line and head height.
    /// Face-on: the head and pelvis start positions.
    static func reference(address: BodyPose, angle: CameraAngle, handedness: Handedness, ball: CGPoint?,
                          aspect: CGFloat? = nil) -> [OverlayLine] {
        let g = ReferenceGeometry(address: address, handedness: handedness, ball: ball, aspect: aspect)
        var lines: [OverlayLine] = []
        switch angle {
        case .downTheLine:
            if let ball = g.ball, let hands = g.addressHands {
                lines.append(OverlayLine(shape: .ray(from: ball, through: hands), color: .green))
            }
            if let ankle = g.trailAnkle {
                lines.append(OverlayLine(shape: .vertical(x: ankle.x, fromY: ankle.y), color: .red))
            }
            // The hip line (臀线), along the back of the butt.
            if let hipX = g.buttX ?? g.hipX, let ankle = g.trailAnkle {
                lines.append(OverlayLine(shape: .vertical(x: hipX, fromY: ankle.y), color: .orange, dashed: true))
            }
            if let headY = g.headY {
                lines.append(OverlayLine(shape: .horizontal(y: headY), color: .white, dashed: true))
            }
        case .faceOn:
            if let head = address.point(.nose) ?? address.point(.neck) {
                lines.append(OverlayLine(shape: .vertical(x: head.x, fromY: 1), color: .white, dashed: true))
            }
            // Lead hip (前胯) at address: a short bar from above the hip to the
            // thigh. By impact the lead hip should have moved up to or past it.
            if let hip = address.point(handedness.leadHip) {
                let body = address.point(.neck).map { hip.y - $0.y } ?? 0.25
                lines.append(OverlayLine(shape: .segment(from: CGPoint(x: hip.x, y: hip.y - 0.25 * body),
                                                         to: CGPoint(x: hip.x, y: hip.y + 0.6 * body)),
                                         color: .blue, width: 5))
            } else if let hipX = g.hipX {
                lines.append(OverlayLine(shape: .vertical(x: hipX, fromY: 1), color: .orange, dashed: true))
            }
        case .unknown:
            break
        }
        return lines
    }
}

/// A smooth curve through points (Catmull-Rom), so a jittery track reads as an arc.
func smoothPath(_ points: [CGPoint]) -> Path {
    var path = Path()
    guard points.count > 1 else { return path }
    // Light averaging first: pose points jitter by a pixel or two.
    let p = points.indices.map { i -> CGPoint in
        let w = points[max(0, i - 1)...min(points.count - 1, i + 1)]
        return CGPoint(x: w.map(\.x).reduce(0, +) / CGFloat(w.count), y: w.map(\.y).reduce(0, +) / CGFloat(w.count))
    }
    path.move(to: p[0])
    for i in 0..<(p.count - 1) {
        let p0 = p[max(0, i - 1)], p1 = p[i], p2 = p[i + 1], p3 = p[min(p.count - 1, i + 2)]
        let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
        let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
        path.addCurve(to: p2, control1: c1, control2: c2)
    }
    return path
}

/// Draws the tracked skeleton, with the hands highlighted (club grip proxy).
/// Lines are see-through so the golfer stays visible under them.
struct SkeletonOverlay: View {
    let pose: BodyPose?
    let imageSize: CGSize
    var fit: ContentFit = .fill
    /// Optional trail of hand positions, drawn as the hands' swing arc.
    var handTrail: [CGPoint] = []
    var lines: [OverlayLine] = []
    /// Tapped ball position, drawn as a ring.
    var ball: CGPoint?
    /// A joint to mark with a dot (the lead hip, face-on).
    var marked: Joint?
    /// Bone colour: green for you, another colour for a pro laid over you.
    var boneColor: Color = .green

    /// How solid the lines are (Settings > Display), 0.15 to 1. Low by
    /// default, so the golfer shows through.
    @AppStorage("guideOpacity") private var opacity = SkeletonOverlay.defaultOpacity
    static let defaultOpacity = 0.4

    var body: some View {
        Canvas { context, size in
            func map(_ p: CGPoint) -> CGPoint {
                mapToView(p, imageSize: imageSize, viewSize: size, fit: fit)
            }

            for line in lines {
                var path = Path()
                switch line.shape {
                case let .vertical(x, fromY):
                    path.move(to: map(CGPoint(x: x, y: fromY)))
                    path.addLine(to: map(CGPoint(x: x, y: 0)))
                case let .horizontal(y):
                    path.move(to: map(CGPoint(x: 0, y: y)))
                    path.addLine(to: map(CGPoint(x: 1, y: y)))
                case let .ray(from, through):
                    let end = CGPoint(x: from.x + (through.x - from.x) * 4, y: from.y + (through.y - from.y) * 4)
                    path.move(to: map(from))
                    path.addLine(to: map(end))
                case let .segment(from, to):
                    path.move(to: map(from))
                    path.addLine(to: map(to))
                case let .polygon(points):
                    guard let first = points.first else { continue }
                    path.move(to: map(first))
                    for p in points.dropFirst() { path.addLine(to: map(p)) }
                    path.closeSubpath()
                    context.fill(path, with: .color(line.color.opacity(opacity * 0.2)))
                case let .box(rect):
                    let a = map(CGPoint(x: rect.minX, y: rect.minY)), b = map(CGPoint(x: rect.maxX, y: rect.maxY))
                    path.addRect(CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y))
                }
                let style = StrokeStyle(lineWidth: line.width, lineCap: line.width > 4 ? .butt : .round, lineJoin: .round,
                                        dash: line.dashed ? [5, 4] : [])
                let strength: Double
                if case .box = line.shape { strength = min(1, opacity + 0.3) } else { strength = opacity }
                context.stroke(path, with: .color(line.color.opacity(strength)), style: style)
            }

            if let ball {
                let c = map(ball)
                context.stroke(Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)),
                               with: .color(.red.opacity(min(1, opacity + 0.3))), lineWidth: 1.5)
            }

            if handTrail.count > 1 {
                context.stroke(smoothPath(handTrail.map(map)), with: .color(.white.opacity(opacity)),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }

            guard let pose else { return }
            var bones = Path()
            for (a, b) in Skeleton.bones {
                guard let pa = pose.point(a), let pb = pose.point(b) else { continue }
                bones.move(to: map(pa))
                bones.addLine(to: map(pb))
            }
            context.stroke(bones, with: .color(boneColor.opacity(opacity * 0.9)),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round))

            for (_, point) in pose.joints {
                let c = map(point)
                context.fill(Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)),
                             with: .color(.white.opacity(min(1, opacity + 0.15))))
            }

            // Hands (the grip) and the marked joint: orange dots with a white rim.
            func marker(_ p: CGPoint) {
                let c = map(p), r: CGFloat = 5
                let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                context.fill(dot, with: .color(.orange.opacity(min(1, opacity + 0.3))))
                context.stroke(dot, with: .color(.white.opacity(min(1, opacity + 0.3))), lineWidth: 1)
            }
            if let marked, let p = pose.point(marked) { marker(p) }
            if let hands = pose.hands { marker(hands) }
        }
        .allowsHitTesting(false)
    }
}
