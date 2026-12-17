import CoreGraphics
import Foundation

/// The ten checkpoints of a swing (the "P system").
enum PPosition: Int, Codable, CaseIterable, Comparable, Identifiable {
    case p1 = 1, p2, p3, p4, p5, p6, p7, p8, p9, p10

    var id: Int { rawValue }
    var label: String { "P\(rawValue)" }

    var name: String {
        switch self {
        case .p1: return "Address"
        case .p2: return "Takeaway, shaft parallel"
        case .p3: return "Lead arm parallel"
        case .p4: return "Top"
        case .p5: return "Lead arm parallel, downswing"
        case .p6: return "Shaft parallel, downswing"
        case .p7: return "Impact"
        case .p8: return "Shaft parallel, follow-through"
        case .p9: return "Trail arm parallel"
        case .p10: return "Finish"
        }
    }

    static func < (a: PPosition, b: PPosition) -> Bool { a.rawValue < b.rawValue }
}

/// One tagged position: when it happened and the body pose at that moment.
struct SwingPositionMark: Codable, Equatable {
    var position: PPosition
    var time: TimeInterval
    var pose: BodyPose
}

/// Everything kept from one swing, from the still address to the finish.
struct SwingCapture {
    /// Time-sorted poses from the start of the address window to the finish.
    var poses: [BodyPose]
    /// Mean pose of the still address window.
    var address: BodyPose
    /// End of the still address window.
    var addressEnd: TimeInterval
    /// Image width ÷ height.
    var aspect: CGFloat
    /// False when the golfer swung without a clear still address (no beep was given).
    var hadAddress: Bool
}

/// Limits a movement must fit to count as a real swing.
struct SwingTiming {
    var backswing: ClosedRange<Double> = 0.45...2.0
    var downswing: ClosedRange<Double> = 0.12...0.6
    /// Hands at impact must come back within this many body heights of address.
    var impactRadius = 0.15
    /// The hands must rise to the address shoulder height, less this (body
    /// heights), to count as a swing: 0 for full swings, more for the half-swing drill.
    var topBelowShoulder = 0.0
    /// Drill: P9 is where the hands topped out after impact (the "L" going through).
    var throughIsTop = false
}

/// Finds P1–P10 in a captured swing.
///
/// Body-only proxies (Vision does not see the club):
/// - P2, P6, P8: the hands cross the address hip height (shaft roughly parallel).
/// - P3, P5: the hands cross the address shoulder height (lead arm roughly parallel).
/// - P4: the highest hands before the downswing.
/// - P7: the hands closest to where they were at address.
/// - P9: the hands cross shoulder height after impact (trail arm roughly parallel).
/// - P10: the hands come to rest at the finish.
struct SwingPositions {
    var marks: [SwingPositionMark]
    var takeawayTime: TimeInterval
    var bodyHeight: Double

    func mark(_ position: PPosition) -> SwingPositionMark? {
        marks.first { $0.position == position }
    }

    var backswingSeconds: Double? {
        mark(.p4).map { $0.time - takeawayTime }
    }

    var downswingSeconds: Double? {
        guard let top = mark(.p4), let impact = mark(.p7) else { return nil }
        return impact.time - top.time
    }

    /// Backswing time ÷ downswing time (tour players are close to 3).
    var tempo: Double? {
        guard let back = backswingSeconds, let down = downswingSeconds, down > 0 else { return nil }
        return back / down
    }

    private struct Sample {
        var time: TimeInterval
        var hands: CGPoint
    }

    static func find(_ capture: SwingCapture, timing: SwingTiming = SwingTiming()) -> SwingPositions? {
        let aspect = capture.aspect
        let address = capture.address
        guard let addressHands = SwingSignals.hands(address, aspect: aspect),
              let bodyHeight = SwingSignals.bodyHeight(address, aspect: aspect), bodyHeight > 0.05,
              let hipY = SwingSignals.pelvis(address, aspect: aspect)?.y,
              let shoulderY = SwingSignals.shoulders(address, aspect: aspect)?.y else { return nil }

        let poses = capture.poses.sorted { $0.time < $1.time }
        let raw: [Sample] = poses.compactMap { pose in
            guard pose.time >= capture.addressEnd - 0.05,
                  let hands = SwingSignals.hands(pose, aspect: aspect) else { return nil }
            return Sample(time: pose.time, hands: hands)
        }
        guard raw.count >= 8 else { return nil }
        let smooth = smoothed(raw)
        let n = raw.count
        func away(_ i: Int) -> Double { SwingSignals.distance(raw[i].hands, addressHands) / bodyHeight }

        // Takeaway: the hands leave address for good. Walk back from the first
        // clear move to the last moment they were still at address.
        guard let firstAway = (0..<n).first(where: { away($0) > 0.06 }) else { return nil }
        var start = firstAway
        while start > 0, away(start - 1) > 0.01 { start -= 1 }
        let takeawayTime = raw[start].time

        // Top: the highest hands, scanning until they come back near address.
        let topLine = shoulderY + CGFloat(timing.topBelowShoulder * bodyHeight)
        var topIndex = firstAway
        var reachedTop = false
        var nearIndex: Int?
        for i in firstAway..<n {
            if smooth[i].y < smooth[topIndex].y { topIndex = i }
            if smooth[i].y < topLine { reachedTop = true }
            if reachedTop, away(i) < timing.impactRadius {
                nearIndex = i
                break
            }
        }
        guard reachedTop, let nearIndex, smooth[topIndex].y < topLine else { return nil }

        // Impact: closest approach to the address hands, refined between samples.
        var impactIndex = nearIndex
        var j = nearIndex
        while j < n, raw[j].time <= raw[nearIndex].time + 0.4 {
            if away(j) < away(impactIndex) { impactIndex = j }
            j += 1
        }
        let (impactTime, impactDistance) = closestApproach(raw, around: impactIndex, to: addressHands)
        guard impactDistance / bodyHeight < timing.impactRadius else { return nil }

        let topTime = raw[topIndex].time
        let backswing = topTime - takeawayTime
        let downswing = impactTime - topTime
        guard timing.backswing.contains(backswing), timing.downswing.contains(downswing) else { return nil }

        var times: [PPosition: TimeInterval] = [.p4: topTime, .p7: impactTime]
        times[.p2] = crossing(smooth, raw, level: hipY, upward: true, in: start...topIndex, first: true)
        times[.p3] = crossing(smooth, raw, level: shoulderY, upward: true, in: start...topIndex, first: true)
        times[.p5] = crossing(smooth, raw, level: shoulderY, upward: false, in: topIndex...impactIndex, first: false)
        times[.p6] = crossing(smooth, raw, level: hipY, upward: false, in: topIndex...impactIndex, first: false)
        if impactIndex < n - 1 {
            let after = impactIndex...(n - 1)
            if let p8 = crossing(smooth, raw, level: hipY, upward: true, in: after, first: true) {
                times[.p8] = p8
            }
            let p9Start = times[.p8].flatMap { t in raw.firstIndex { $0.time >= t } } ?? impactIndex
            if p9Start < n - 1 {
                times[.p9] = crossing(smooth, raw, level: shoulderY, upward: true, in: p9Start...(n - 1), first: true)
            }
            if timing.throughIsTop {
                // The L going through: the highest hands in the second after impact.
                let window = after.filter { raw[$0].time <= impactTime + 1.2 }
                if let high = window.min(by: { smooth[$0].y < smooth[$1].y }), high > impactIndex,
                   smooth[high].y < hipY {
                    times[.p9] = raw[high].time
                }
            }
            times[.p10] = finishTime(raw, from: times[.p9] ?? impactTime + 0.3, bodyHeight: bodyHeight)
        }

        var marks = [SwingPositionMark(position: .p1, time: capture.addressEnd, pose: address)]
        for position in PPosition.allCases where position != .p1 {
            guard let time = times[position], let pose = BodyPose.at(time, in: poses) else { continue }
            marks.append(SwingPositionMark(position: position, time: time, pose: pose))
        }
        return SwingPositions(marks: marks, takeawayTime: takeawayTime, bodyHeight: bodyHeight)
    }

    /// Three-sample moving average of the hands.
    private static func smoothed(_ samples: [Sample]) -> [CGPoint] {
        samples.indices.map { i in
            let lo = max(0, i - 1), hi = min(samples.count - 1, i + 1)
            let window = samples[lo...hi].map(\.hands)
            let k = CGFloat(window.count)
            return CGPoint(x: window.map(\.x).reduce(0, +) / k, y: window.map(\.y).reduce(0, +) / k)
        }
    }

    /// Time the hands cross a height (y is down: "upward" means y decreasing).
    private static func crossing(_ smooth: [CGPoint], _ raw: [Sample], level: CGFloat, upward: Bool,
                                 in range: ClosedRange<Int>, first: Bool) -> TimeInterval? {
        guard range.count > 1 else { return nil }
        var found: TimeInterval?
        for i in (range.lowerBound + 1)...range.upperBound {
            let a = smooth[i - 1].y, b = smooth[i].y
            let crosses = upward ? (a > level && b <= level) : (a < level && b >= level)
            guard crosses else { continue }
            let f = Double((level - a) / (b - a))
            found = raw[i - 1].time + (raw[i].time - raw[i - 1].time) * f
            if first { return found }
        }
        return found
    }

    /// Closest point to `target` on the hand path segments next to `index`.
    private static func closestApproach(_ raw: [Sample], around index: Int,
                                        to target: CGPoint) -> (TimeInterval, Double) {
        var best = (raw[index].time, SwingSignals.distance(raw[index].hands, target))
        for (a, b) in [(index - 1, index), (index, index + 1)] where a >= 0 && b < raw.count {
            let pa = raw[a].hands, pb = raw[b].hands
            let dx = Double(pb.x - pa.x), dy = Double(pb.y - pa.y)
            let len2 = dx * dx + dy * dy
            guard len2 > 0 else { continue }
            let f = max(0, min(1, (Double(target.x - pa.x) * dx + Double(target.y - pa.y) * dy) / len2))
            let p = CGPoint(x: pa.x + CGFloat(dx * f), y: pa.y + CGFloat(dy * f))
            let d = SwingSignals.distance(p, target)
            if d < best.1 { best = (raw[a].time + (raw[b].time - raw[a].time) * f, d) }
        }
        return best
    }

    /// First moment after `start` when the hands stay still for a quarter second.
    private static func finishTime(_ raw: [Sample], from start: TimeInterval, bodyHeight: Double) -> TimeInterval? {
        guard let first = raw.firstIndex(where: { $0.time >= start }) else { return nil }
        for i in first..<raw.count {
            let window = raw[i...].prefix { $0.time <= raw[i].time + 0.25 }
            guard let last = window.last, last.time - raw[i].time >= 0.2 else { break }
            if SwingSignals.spread(window.map(\.hands)) / bodyHeight < 0.03 { return raw[i].time }
        }
        return raw.last?.time
    }
}
