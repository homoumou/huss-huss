import CoreGraphics
import Foundation

/// How the clubface looks at the top, from down the line.
enum FaceAtTop: String, Codable {
    /// Leading edge more upright than the lead forearm: toe hanging down.
    case open
    /// Leading edge about parallel to the lead forearm.
    case square
    /// Leading edge flatter than the lead forearm: face turned up to the sky.
    case closed
}

/// The club head at the top of the backswing (P4), found at the end of the shaft.
struct ClubfaceReading: Codable, Equatable {
    var position: PPosition
    /// Middle of the club head (normalized, top-left origin).
    var head: CGPoint
    /// Size of the patch to show around the head, as a fraction of the image height.
    var zoom: Double
    /// Long axis of the head's outline (heel to toe, about the leading edge),
    /// in degrees: 0 is horizontal, 90 is upright. Nil when the outline is too round to tell.
    var edgeAngle: Double?
    /// Lead forearm (elbow to wrist), same convention.
    var forearmAngle: Double?
    /// How long the head's outline is against its width; above about 1.6 the axis is clear.
    var elongation: Double

    /// Open, square or closed, only when both lines are there and the outline is clear.
    var verdict: FaceAtTop? {
        guard let edge = edgeAngle, let arm = forearmAngle, elongation >= ClubfaceEstimator.minElongation else { return nil }
        // Compare how far each line leans away from upright.
        let edgeLean = abs(90 - edge), armLean = abs(90 - arm)
        if edgeLean < armLean - ClubfaceEstimator.squareBand { return .open }
        if edgeLean > armLean + ClubfaceEstimator.squareBand { return .closed }
        return .square
    }
}

/// Reads the clubface at the top with plain image analysis, down the line.
///
/// At the top the club is nearly still, so the head is sharp. It is taken as the
/// blob of pixels that differ from the sky or trees around it, just past the end
/// of the shaft. The long axis of that blob runs heel to toe, close to the
/// leading edge, and is compared with the lead forearm: parallel is square, more
/// upright (toe down) is open, flatter (face to the sky) is closed. The head is
/// small in the picture, so this is an estimate; the replay shows the head
/// enlarged next to the forearm line so the golfer can judge it by eye.
enum ClubfaceEstimator {
    static let minElongation = 1.6
    /// Degrees either way of the forearm that still count as square.
    static let squareBand = 15.0

    /// - Parameters:
    ///   - shaft: the shaft found at P4, with its head end.
    ///   - pose: the pose at P4, for the lead forearm.
    static func estimate(in f: LumaFrame, shaft: ShaftReading, pose: BodyPose?, handedness: Handedness,
                         bodyHeight: Double) -> ClubfaceReading? {
        guard let head = shaft.head else { return nil }
        let W = Double(f.width), Hh = Double(f.height)
        let h = bodyHeight * Hh
        guard h > 40 else { return nil }
        let arm = forearmAngle(pose, handedness: handedness, width: W, height: Hh)
        // Without a clear outline, still give the head's place so it can be shown enlarged.
        let plain = ClubfaceReading(position: shaft.position, head: head, zoom: 0.16 * bodyHeight,
                                    edgeAngle: nil, forearmAngle: arm, elongation: 0)
        let dx = Double(shaft.direction.x), dy = Double(shaft.direction.y)
        let hx = Double(head.x) * W, hy = Double(head.y) * Hh
        // Where the shaft line stops is at the hosel, or partway up the blade when
        // the blade carries the line on; look all round it.
        let cx = hx + dx * 0.01 * h, cy = hy + dy * 0.01 * h
        let R = max(8.0, 0.1 * h)
        let x0 = Int(max(0, cx - R)), x1 = Int(min(W - 2, cx + R))
        let y0 = Int(max(0, cy - R)), y1 = Int(min(Hh - 2, cy + R))
        guard x1 - x0 > 8, y1 - y0 > 8 else { return plain }
        let bw = x1 - x0 + 1, bh = y1 - y0 + 1

        func luma(_ x: Int, _ y: Int) -> Double { Double(f.pixels[y * f.width + x]) }
        // Background: the window's border.
        var border: [Double] = []
        for x in x0...x1 { border.append(luma(x, y0)); border.append(luma(x, y1)) }
        for y in y0...y1 { border.append(luma(x0, y)); border.append(luma(x1, y)) }
        border.sort()
        let bg = border[border.count / 2]
        let mad = border.map { abs($0 - bg) }.sorted()[border.count / 2]
        let threshold = max(14, 3.5 * 1.4826 * mad)

        // Pixels that stand out, leaving out a thin strip along the shaft below the head.
        var mask = [Bool](repeating: false, count: bw * bh)
        let strip = max(2.0, 0.006 * h)
        for y in y0...y1 {
            for x in x0...x1 {
                let along = (Double(x) - hx) * dx + (Double(y) - hy) * dy
                let across = abs(-(Double(x) - hx) * dy + (Double(y) - hy) * dx)
                if along < -0.02 * h && across <= strip { continue }
                mask[(y - y0) * bw + (x - x0)] = abs(luma(x, y) - bg) > threshold
            }
        }
        // The piece connected to the shaft's end (seeded within a small radius of it).
        let seedR = max(3.0, 0.03 * h)
        var seen = [Bool](repeating: false, count: bw * bh)
        var best: [Int] = []
        for y in y0...y1 {
            for x in x0...x1 {
                let i = (y - y0) * bw + (x - x0)
                guard mask[i], !seen[i], hypot(Double(x) - hx, Double(y) - hy) <= seedR else { continue }
                var stack = [i], piece: [Int] = []
                seen[i] = true
                while let j = stack.popLast() {
                    piece.append(j)
                    let jx = j % bw, jy = j / bw
                    for (nx, ny) in [(jx - 1, jy), (jx + 1, jy), (jx, jy - 1), (jx, jy + 1)]
                    where nx >= 0 && ny >= 0 && nx < bw && ny < bh {
                        let k = ny * bw + nx
                        if mask[k] && !seen[k] { seen[k] = true; stack.append(k) }
                    }
                }
                if piece.count > best.count { best = piece }
            }
        }
        // An iron head covers about 0.07 × 0.02 body heights; much less is only the shaft's tip.
        guard best.count >= max(10, Int(0.0004 * h * h)) else { return plain }
        // A piece that runs into the window's edge is background (a tree, a cloud), not a club head.
        let touchesEdge = best.contains { j in
            let jx = j % bw, jy = j / bw
            return (jx == 0 && x0 > 0) || (jy == 0 && y0 > 0) || jx == bw - 1 || jy == bh - 1
        }
        guard !touchesEdge else { return plain }

        // Second moments of the piece give its long axis.
        let n = Double(best.count)
        var mx = 0.0, my = 0.0
        for j in best { mx += Double(j % bw); my += Double(j / bw) }
        mx /= n; my /= n
        var sxx = 0.0, syy = 0.0, sxy = 0.0
        for j in best {
            let ex = Double(j % bw) - mx, ey = Double(j / bw) - my
            sxx += ex * ex; syy += ey * ey; sxy += ex * ey
        }
        sxx /= n; syy /= n; sxy /= n
        let tr = sxx + syy, det = sxx * syy - sxy * sxy
        let gap = sqrt(max(0, tr * tr / 4 - det))
        let l1 = tr / 2 + gap, l2 = max(tr / 2 - gap, 0.25)
        let elongation = sqrt(l1 / l2)
        let axis = 0.5 * atan2(2 * sxy, sxx - syy)
        let center = CGPoint(x: (Double(x0) + mx) / W, y: (Double(y0) + my) / Hh)

        return ClubfaceReading(
            position: shaft.position, head: center, zoom: 0.16 * bodyHeight,
            edgeAngle: elongation >= 1.2 ? lineAngle(cos(axis), sin(axis)) : nil,
            forearmAngle: arm,
            elongation: elongation)
    }

    /// Lead elbow to lead wrist, in degrees from horizontal (0…180, image up is positive).
    static func forearmAngle(_ pose: BodyPose?, handedness: Handedness, width: Double, height: Double) -> Double? {
        guard let e = pose?.point(handedness.leadElbow), let w = pose?.point(handedness.leadWrist) else { return nil }
        let dx = Double(w.x - e.x) * width, dy = Double(w.y - e.y) * height
        guard hypot(dx, dy) > 2 else { return nil }
        return lineAngle(dx, dy)
    }

    /// Angle of an undirected line in image pixels: 0 horizontal, 90 upright,
    /// going counter-clockwise as seen on screen (image y points down).
    static func lineAngle(_ dx: Double, _ dy: Double) -> Double {
        var a = atan2(-dy, dx) * 180 / .pi
        if a < 0 { a += 180 }
        if a >= 180 { a -= 180 }
        return a
    }

    /// Looks for the club head at the top (P4), down the line, in a frame taken at P4.
    static func reading(_ a: SwingAnalysis, frame: LumaFrame) -> ClubfaceReading? {
        guard a.angle == .downTheLine, let mark = a.mark(.p4), let hands = mark.pose.hands,
              let shaft = ShaftEstimator.estimate(in: frame, hands: hands, bodyHeight: a.bodyHeight,
                                                  position: .p4, towardBall: a.towardBall) else { return nil }
        return estimate(in: frame, shaft: shaft, pose: mark.pose, handedness: a.handedness, bodyHeight: a.bodyHeight)
    }
}
