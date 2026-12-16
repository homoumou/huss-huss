import CoreGraphics
import Foundation

/// Finds the golf ball at address, filmed down the line: a small bright round
/// spot on the ground beyond the toes, darker on every side. White shoes,
/// range lines and the club head are told apart by size and by needing to be
/// darker all round (a line stays bright along its length).
enum BallFinder {
    struct Limits {
        /// Ball radius, in body heights (a 43 mm ball on a ~1.4 m neck-to-ankle body is ~0.015).
        var minRadius = 0.008
        var maxRadius = 0.022
        /// The usual radius; spots much bigger or smaller score lower.
        var typicalRadius = 0.014
        /// Grey levels the ball must stand out from its surroundings on every side.
        var minContrast = 28.0
        var minBrightness = 110.0
        /// Search area beyond the toe-side ankle, in body heights.
        var nearest = 0.18
        var farthest = 1.0
        var above = 0.14
        var below = 0.12
    }

    struct Result: Equatable {
        /// Normalized, top-left origin.
        var point: CGPoint
        /// How much brighter than its surroundings (grey levels).
        var contrast: Double
        /// 0–1: how clearly it beats the next best spot elsewhere.
        var confidence: Double
    }

    /// - Parameters:
    ///   - hint: where the address shaft line meets the ground, if it was found; the ball is near it.
    static func find(in frame: LumaFrame, address pose: BodyPose, bodyHeight: Double, towardBall: Double,
                     hint: CGPoint? = nil, limits: Limits = Limits()) -> Result? {
        let w = frame.width, h = frame.height
        let pixels = frame.ballPixels ?? frame.pixels
        guard w > 8, h > 8, let la = pose.point(.leftAnkle) ?? pose.point(.rightAnkle),
              let ra = pose.point(.rightAnkle) ?? pose.point(.leftAnkle) else { return nil }
        let H = bodyHeight * Double(h)  // body height in pixels (pixels are square)
        guard H > 40 else { return nil }
        let tb = towardBall >= 0 ? 1.0 : -1.0
        let feetY = Double(max(la.y, ra.y)) * Double(h)
        let toeX = (tb > 0 ? Double(max(la.x, ra.x)) : Double(min(la.x, ra.x))) * Double(w)

        let x0 = toeX + tb * limits.nearest * H, x1 = toeX + tb * limits.farthest * H
        let rMax = max(3, Int((limits.maxRadius * H).rounded()))
        let rMin = max(2, Int((limits.minRadius * H).rounded()))
        let margin = 3 * rMax
        // Centres keep the whole ball in the picture; the surroundings past the
        // edge repeat the edge pixels.
        let minX = max(rMax, Int(min(x0, x1))), maxX = min(w - 1 - rMax, Int(max(x0, x1)))
        let minY = max(rMax, Int(feetY - limits.above * H)), maxY = min(h - 1 - rMax, Int(feetY + limits.below * H))
        guard minX < maxX, minY < maxY else { return nil }

        // Integral image over the search area plus margin.
        let ox = minX - margin, oy = minY - margin
        let iw = maxX - minX + 2 * margin + 2, ih = maxY - minY + 2 * margin + 2
        var integral = [Int](repeating: 0, count: (iw + 1) * (ih + 1))
        for y in 0..<ih {
            var row = 0
            let sy = min(h - 1, max(0, oy + y))
            for x in 0..<iw {
                let sx = min(w - 1, max(0, ox + x))
                row += Int(pixels[sy * w + sx])
                integral[(y + 1) * (iw + 1) + x + 1] = integral[y * (iw + 1) + x + 1] + row
            }
        }
        /// Mean over the square of half-side `a` centred at (cx, cy), image pixels.
        func mean(_ cx: Int, _ cy: Int, _ a: Int) -> Double {
            let xa = cx - a - ox, xb = cx + a + 1 - ox, ya = cy - a - oy, yb = cy + a + 1 - oy
            let s = integral[yb * (iw + 1) + xb] - integral[ya * (iw + 1) + xb]
                - integral[yb * (iw + 1) + xa] + integral[ya * (iw + 1) + xa]
            return Double(s) / Double((2 * a + 1) * (2 * a + 1))
        }

        struct Spot { var x: Int; var y: Int; var r: Int; var score: Double; var contrast: Double; var inner: Double }
        var spots: [Spot] = []
        let hintPx = hint.map { (Double($0.x) * Double(w), Double($0.y) * Double(h)) }
        for cy in minY...maxY {
            for cx in minX...maxX {
                var best: Spot?
                for r in rMin...rMax {
                    let a = max(1, Int((0.65 * Double(r)).rounded()))
                    let inner = mean(cx, cy, a)
                    guard inner >= limits.minBrightness else { continue }
                    // Just outside the edge: a bigger white thing stays bright there.
                    let d = Int((1.6 * Double(r)).rounded())
                    let around = max(mean(cx - d, cy, a), mean(cx + d, cy, a), mean(cx, cy - d, a), mean(cx, cy + d, a),
                                     mean(cx - d, cy - d, a), mean(cx + d, cy + d, a),
                                     mean(cx - d, cy + d, a), mean(cx + d, cy - d, a))
                    let contrast = inner - around
                    guard contrast >= limits.minContrast else { continue }
                    let size = log(Double(r) / (limits.typicalRadius * H))
                    var score = contrast * exp(-size * size / (2 * 0.4 * 0.4))
                    if let (hx, hy) = hintPx {
                        let dist = hypot(Double(cx) - hx, Double(cy) - hy) / H
                        score *= 1 / (1 + dist / 0.12)
                    }
                    if best == nil || score > best!.score { best = Spot(x: cx, y: cy, r: r, score: score, contrast: contrast, inner: inner) }
                }
                if let best { spots.append(best) }
            }
        }
        guard let top = spots.max(by: { $0.score < $1.score }) else { return nil }
        // Best rival well away from this spot (another ball, a sprinkler head...).
        let apart = Double(max(4 * top.r, Int(0.06 * H)))
        let rival = spots.lazy.filter { hypot(Double($0.x - top.x), Double($0.y - top.y)) > apart }
            .map(\.score).max() ?? 0
        // Sub-pixel centre: weighted by how far above half-way to the surroundings each pixel is.
        var sx = 0.0, sy = 0.0, sw = 0.0
        let a = max(1, top.r)
        let threshold = top.inner - top.contrast / 2
        for y in (top.y - a)...(top.y + a) {
            for x in (top.x - a)...(top.x + a) where x >= 0 && y >= 0 && x < w && y < h {
                let v = max(0, Double(pixels[y * w + x]) - threshold)
                sx += Double(x) * v; sy += Double(y) * v; sw += v
            }
        }
        let px = sw > 0 ? sx / sw : Double(top.x), py = sw > 0 ? sy / sw : Double(top.y)
        return Result(point: CGPoint(x: (px + 0.5) / Double(w), y: (py + 0.5) / Double(h)),
                      contrast: top.contrast, confidence: 1 - rival / top.score)
    }

    /// The ball for a down-the-line analysis: the bright spot near where the
    /// address shaft meets the ground, else the club head at address.
    static func ball(for a: SwingAnalysis, frames: FrameRing) -> CGPoint? {
        guard a.angle == .downTheLine, let p1 = a.mark(.p1), let address = a.address,
              let frame = frames.addressFrame.flatMap({ abs($0.time - p1.time) < 3 ? $0 : nil })
                ?? frames.frame(at: p1.time, tolerance: 0.6)
        else { return ShaftEstimator.ballFromAddress(a) }
        return ball(in: frame, address: address, bodyHeight: a.bodyHeight, towardBall: a.towardBall,
                    clubHead: ShaftEstimator.ballFromAddress(a))
    }

    /// Live, the moment the golfer settles at address (down the line).
    static func ball(in frame: LumaFrame, address: BodyPose, aspect: CGFloat) -> CGPoint? {
        guard let h = SwingSignals.bodyHeight(address, aspect: aspect), let hands = address.hands,
              let root = address.point(.root) else { return nil }
        let tb: Double = hands.x >= root.x ? 1 : -1
        let head = ShaftEstimator.estimate(in: frame, hands: hands, bodyHeight: h, position: .p1, towardBall: tb)
            .flatMap { r -> CGPoint? in
                guard r.confidence >= 0.35, let head = r.head, (0.03...0.97).contains(head.x), head.y < 0.98,
                      Double(head.y - r.grip.y) > 0.25 * h else { return nil }
                return head
            }
        return ball(in: frame, address: address, bodyHeight: h, towardBall: tb, clubHead: head)
    }

    /// The bright spot, helped by the club head if that was found; the club head alone otherwise.
    static func ball(in frame: LumaFrame, address: BodyPose, bodyHeight: Double, towardBall: Double,
                     clubHead: CGPoint?) -> CGPoint? {
        if let found = find(in: frame, address: address, bodyHeight: bodyHeight, towardBall: towardBall,
                            hint: clubHead), found.confidence >= 0.25 || clubHead != nil {
            return found.point
        }
        return clubHead
    }
}
