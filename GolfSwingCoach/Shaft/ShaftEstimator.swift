import CoreGraphics
import Foundation

/// Where the club shaft was found in one frame.
struct ShaftReading: Codable, Equatable {
    var position: PPosition
    /// A point on the shaft next to the hands (normalized, top-left origin).
    var grip: CGPoint
    /// Unit direction from the grip toward the club head, in square space
    /// (x scaled by the aspect ratio, so angles are true).
    var direction: CGPoint
    /// 0…1: how clearly one thin straight line stood out from everything else.
    var confidence: Double
    /// The club head end (normalized), when the end of the shaft was found.
    var head: CGPoint?

    /// The shaft line extended through the grip, past the butt end, to height `y`
    /// (normalized). Nil if the butt end does not point down toward it.
    func groundPoint(atY y: CGFloat, aspect: CGFloat) -> CGPoint? {
        let down = CGPoint(x: -direction.x, y: -direction.y)
        guard down.y > 0.05, y > grip.y else { return nil }
        let t = (y - grip.y) / down.y
        return CGPoint(x: grip.x + t * down.x / aspect, y: y)
    }
}

/// Finds the club shaft near the hands with plain image analysis: the shaft is
/// the one thin straight line, lighter or darker than both sides of it, that
/// leaves the hands. Works best when the club is moving slowly (address, the
/// early backswing, the end of the follow-through); in the blurred downswing it
/// often finds nothing, and then the checks that need it are skipped.
enum ShaftEstimator {
    struct Limits {
        /// Where the shaft is looked for, in body heights from the grip.
        var from = 0.10, to = 0.50
        /// How far the shaft may pass from the wrists' midpoint, in body heights.
        var gripOffset = 0.06
        /// Lowest mean contrast (grey levels) and peak clarity to accept.
        var minScore = 3.0
        var minConfidence = 0.25
    }

    /// - Parameters:
    ///   - hands: midpoint of the wrists, normalized.
    ///   - bodyHeight: neck-to-ankles at address, as a fraction of the image height.
    ///   - towardBall: image x direction from the golfer to the ball (+1 or -1),
    ///     down the line. Only directions a shaft can have at `position` are searched,
    ///     so long straight lines in the background are not taken for it.
    static func estimate(in frame: LumaFrame, hands: CGPoint, bodyHeight: Double, position: PPosition,
                         towardBall: Double, limits: Limits = Limits()) -> ShaftReading? {
        guard let allowed = searchRange(position, towardBall: towardBall) else { return nil }
        let W = Double(frame.width), Hh = Double(frame.height)
        let h = bodyHeight * Hh
        guard h > 40 else { return nil }
        let hx = Double(hands.x) * W, hy = Double(hands.y) * Hh
        let side = max(2.0, 0.009 * h)
        let r0 = limits.from * h, r1 = limits.to * h
        let maxOffset = limits.gripOffset * h

        func score(_ angle: Double, _ offset: Double) -> Double {
            let dx = cos(angle), dy = sin(angle)
            let nx = -dy, ny = dx
            let ox = hx + nx * offset, oy = hy + ny * offset
            var bright = 0.0, dark = 0.0, n = 0.0, seenBright = 0.0, seenDark = 0.0
            var r = r0
            while r <= r1 {
                let x = ox + dx * r, y = oy + dy * r
                let c = frame.sample(x, y), a = frame.sample(x + nx * side, y + ny * side)
                let b = frame.sample(x - nx * side, y - ny * side)
                if c.isNaN || a.isNaN || b.isNaN { break }
                let lighter = min(c - a, c - b), darker = min(a - c, b - c)
                bright += max(0, lighter)
                dark += max(0, darker)
                if lighter > 6 { seenBright += 1 }
                if darker > 6 { seenDark += 1 }
                n += 1
                r += 1
            }
            // A line that runs out of the picture early is not trusted.
            guard n >= (r1 - r0) * 0.6 else { return 0 }
            // A real shaft runs along most of the search length; a background line
            // that only crosses it briefly covers little of it, so weigh by coverage.
            return max(bright * seenBright, dark * seenDark) / (n * n)
        }

        // Coarse search over angle and sideways offset, then refine.
        var results: [(angle: Double, offset: Double, score: Double)] = []
        for deg in stride(from: 0.0, to: 360.0, by: 2.0) {
            let angle = deg * .pi / 180
            guard allowed(cos(angle), sin(angle)) else { continue }
            var best = (offset: 0.0, score: 0.0)
            for offset in stride(from: -maxOffset, through: maxOffset, by: max(1, side * 0.75)) {
                let s = score(angle, offset)
                if s > best.score { best = (offset, s) }
            }
            results.append((angle, best.offset, best.score))
        }
        guard let peak = results.max(by: { $0.score < $1.score }), peak.score > 0 else { return nil }
        var angle = peak.angle, offset = peak.offset, best = peak.score
        for da in stride(from: -2.0, through: 2.0, by: 0.5) {
            let a = peak.angle + da * .pi / 180
            guard allowed(cos(a), sin(a)) else { continue }
            for doff in stride(from: -side, through: side, by: 0.5) {
                let s = score(a, peak.offset + doff)
                if s > best { (angle, offset, best) = (peak.angle + da * .pi / 180, peak.offset + doff, s) }
            }
        }
        // Clarity: the best line against the best one pointing elsewhere (> 12° away).
        let rival = results.filter { abs(angularDistance($0.angle, peak.angle)) > 12 * .pi / 180 }
            .map(\.score).max() ?? 0
        let confidence = best > 0 ? 1 - rival / best : 0
        guard best >= limits.minScore, confidence >= limits.minConfidence else { return nil }

        let dx = cos(angle), dy = sin(angle)
        let gx = hx - dy * offset, gy = hy + dx * offset
        let head = headEnd(frame, gx, gy, dx, dy, side, r0, h)
        return ShaftReading(
            position: position,
            grip: CGPoint(x: gx / W, y: gy / Hh),
            direction: CGPoint(x: dx, y: dy),   // pixels are square, so this is square space
            confidence: confidence,
            head: head.map { CGPoint(x: $0.0 / W, y: $0.1 / Hh) })
    }

    /// Walks out along the shaft until the line stops; that is the club head.
    private static func headEnd(_ f: LumaFrame, _ gx: Double, _ gy: Double, _ dx: Double, _ dy: Double,
                                _ side: Double, _ r0: Double, _ h: Double) -> (Double, Double)? {
        let nx = -dy, ny = dx
        var profile: [Double] = []
        var r = r0
        while r < 0.9 * h {
            let x = gx + dx * r, y = gy + dy * r
            let c = f.sample(x, y), a = f.sample(x + nx * side, y + ny * side), b = f.sample(x - nx * side, y - ny * side)
            if c.isNaN || a.isNaN || b.isNaN { break }
            profile.append(max(abs(min(c - a, c - b)), abs(min(a - c, b - c))))
            r += 1
        }
        guard profile.count > 20 else { return nil }
        let typical = profile.prefix(Int(0.3 * h)).sorted()[profile.prefix(Int(0.3 * h)).count / 2]
        guard typical > 0 else { return nil }
        // Smoothed over 7 px; the end is the last place it is still a third of typical.
        var end = 0
        for i in 0..<profile.count {
            let window = profile[max(0, i - 3)...min(profile.count - 1, i + 3)]
            if window.reduce(0, +) / Double(window.count) > typical / 3 { end = i } else if Double(i - end) > 0.05 * h { break }
        }
        let rEnd = r0 + Double(end)
        return (gx + dx * rEnd, gy + dy * rEnd)
    }

    /// Looks for the shaft at address and at the positions the checks use.
    static func readings(_ a: SwingAnalysis, frames: FrameRing) -> [ShaftReading] {
        var result: [ShaftReading] = []
        for p in [PPosition.p1, .p3, .p5, .p9, .p10] {
            guard let mark = a.mark(p), let hands = mark.pose.hands,
                  let frame = frames.frame(at: mark.time, tolerance: p == .p1 ? 0.6 : 0.03) else { continue }
            if let r = estimate(in: frame, hands: hands, bodyHeight: a.bodyHeight, position: p, towardBall: a.towardBall) {
                result.append(r)
            }
        }
        return result
    }

    /// The club head at address, when it was found clearly enough to stand in for the ball.
    static func ballFromAddress(_ a: SwingAnalysis) -> CGPoint? {
        guard let r = a.shaft(.p1), r.confidence >= 0.35, let head = r.head,
              (0.03...0.97).contains(head.x), head.y < 0.98,
              Double(head.y - r.grip.y) > 0.25 * a.bodyHeight else { return nil }
        return head
    }

    /// Directions (from the grip toward the club head) the shaft can point, down the line.
    /// Positions where the shaft lies flat across the picture (P2, P6, P8) or is a blur (P7) are not searched.
    static func searchRange(_ position: PPosition, towardBall: Double) -> ((Double, Double) -> Bool)? {
        switch position {
        case .p1:
            // From the hands down toward the ball, 25–80° below horizontal.
            return { dx, dy in dy > 0.42 && dy < 0.985 && dx * towardBall > 0 }
        case .p3, .p4, .p5, .p9, .p10:
            // Club head up, and not out over the ball.
            return { dx, dy in dy < -0.2 && dx * towardBall < 0.35 }
        default:
            return nil
        }
    }

    private static func angularDistance(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 2 * .pi)
        if d > .pi { d -= 2 * .pi }
        if d < -.pi { d += 2 * .pi }
        return d
    }
}
