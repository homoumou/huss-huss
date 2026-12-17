import CoreGraphics
import Foundation

/// Something wrong with how the golfer is framed.
enum FramingIssue: String, Codable, CaseIterable {
    case noGolfer, feetMissing, headMissing, tooFar, outOfFrame
}

enum DetectorPhase: String {
    case noGolfer, settingUp, address, swinging
}

enum SwingEvent {
    /// Said after the issue has lasted a moment, and repeated now and then while it lasts.
    case framing(FramingIssue)
    /// A looser still moment: a swing may follow without a clear pause at
    /// address, so recording should start now.
    case settling
    /// That moment passed without a swing (and without a clear address).
    case unsettled
    /// The golfer is still at address and fully in frame.
    case addressReady(CameraAngle)
    /// The hands left address: stop talking.
    case swingStarted
    /// It was a waggle or a rehearsal; the golfer is back at address.
    case swingCancelled
    case swingFinished(SwingCapture, SwingPositions)
    /// The golfer walked off, left the frame, or the movement was not a swing.
    case abandoned
}

/// Tuning numbers for live detection. Distances are in body heights (H).
struct DetectorThresholds {
    var addressStillSeconds = 0.4
    /// Max spread of the hands around their mean during the still window.
    var addressHandsRange = 0.04
    var addressPelvisRange = 0.03
    /// A shorter, looser stillness, used when the golfer swings without a clear pause.
    var looseStillSeconds = 0.25
    var looseRange = 0.06
    var looseValidSeconds = 1.5
    /// Hands this far from address start the swing...
    var takeawayDistance = 0.06
    /// ...unless the pelvis moved this much too (the golfer is stepping).
    var stepDistance = 0.08
    var walkAwayDistance = 0.25
    var maxAddressSeconds = 45.0
    var framingReportAfter = 1.5
    var noGolferReportAfter = 4.0
    var framingRepeat = 12.0
    var framingLostSeconds = 3.0
    var maxTimeToTop = 2.0
    var maxTimeFromTopToImpact = 1.2
    var finishAfterImpact = 0.8
    var finishStillSeconds = 0.3
    var swingDropoutSeconds = 1.0
    /// Neck-to-ankle height in image heights below which the golfer is too far away.
    var minBodyHeight = 0.2
    /// Address needs both hands together on the grip (off for one-handed drills).
    var requireHandsTogether = true
}

/// Watches the live pose stream and finds address, swing start and finish.
///
/// Feed it every frame's pose (nil when nobody was found) in time order, from
/// one queue. It is also run over imported videos.
struct SwingDetector {
    let aspect: CGFloat
    var thresholds: DetectorThresholds
    var timing: SwingTiming
    private(set) var phase: DetectorPhase = .noGolfer

    private struct AddressRef {
        var pose: BodyPose
        var hands: CGPoint
        var pelvis: CGPoint
        var shoulderY: CGFloat
        var bodyHeight: Double
        var windowStart: TimeInterval
        var end: TimeInterval
        var strict: Bool
    }

    private struct SwingProgress {
        var ref: AddressRef
        var poses: [BodyPose]
        var takeawayTime: TimeInterval
        var lastPoseTime: TimeInterval
        var reachedTop = false
        var topY = CGFloat.greatestFiniteMagnitude
        var topTime: TimeInterval
        var backAtAddressSince: TimeInterval?
        var nearAddress = false
        var closest = Double.greatestFiniteMagnitude
        var closestTime: TimeInterval = 0
        var impactTime: TimeInterval?
    }

    /// Poses from the last two seconds (setting up and at address).
    private var recent: [BodyPose] = []
    private var address: AddressRef?
    private var addressSince: TimeInterval = 0
    private var loose: AddressRef?
    private var swing: SwingProgress?

    private var noPoseSince: TimeInterval?
    private var issue: FramingIssue?
    private var issueSince: TimeInterval = 0
    private var lastReported: (issue: FramingIssue, time: TimeInterval)?

    init(aspect: CGFloat, thresholds: DetectorThresholds = DetectorThresholds(), timing: SwingTiming = SwingTiming()) {
        self.aspect = aspect
        self.thresholds = thresholds
        self.timing = timing
    }

    mutating func process(_ pose: BodyPose?, time: TimeInterval) -> [SwingEvent] {
        var events: [SwingEvent] = []
        if phase == .swinging {
            processSwing(pose, time: time, events: &events)
        } else {
            processSetup(pose, time: time, events: &events)
        }
        return events
    }

    // MARK: Setting up and address

    private mutating func processSetup(_ pose: BodyPose?, time: TimeInterval, events: inout [SwingEvent]) {
        if let candidate = loose, time - candidate.end > thresholds.looseValidSeconds {
            loose = nil
            events.append(.unsettled)
        }
        guard let pose else {
            let since = noPoseSince ?? time
            noPoseSince = since
            if phase == .address {
                if time - since > thresholds.framingLostSeconds {
                    events.append(.abandoned)
                    resetToSetup()
                    phase = .noGolfer
                }
            } else if time - since > 0.5 {
                phase = .noGolfer
                recent.removeAll()
            }
            report(.noGolfer, at: time, events: &events)
            return
        }
        noPoseSince = nil

        if let framing = framingIssue(pose) {
            report(framing, at: time, events: &events)
            if phase == .address {
                if time - issueSince > thresholds.framingLostSeconds {
                    events.append(.abandoned)
                    resetToSetup()
                }
            } else {
                phase = .settingUp
            }
            return
        }
        issue = nil

        recent.append(pose)
        recent.removeAll { $0.time < time - 2.0 }
        if phase == .noGolfer { phase = .settingUp }

        if phase == .address, let ref = address {
            processAddress(pose, ref: ref, time: time, events: &events)
            return
        }

        if let ref = stillAddress(at: time, strict: true) {
            address = ref
            addressSince = time
            loose = nil
            phase = .address
            events.append(.addressReady(CameraAngleClassifier.classify(ref.pose, aspect: aspect)))
            return
        }

        // No clear pause: remember a looser still moment, and if the hands
        // then go above the shoulders, treat it as the start of a swing.
        if let ref = stillAddress(at: time, strict: false) {
            if loose == nil { events.append(.settling) }
            loose = ref
        }
        if let candidate = loose {
            if let hands = SwingSignals.hands(pose, aspect: aspect), hands.y < topLine(candidate) {
                loose = nil
                beginSwing(from: candidate, events: &events)
            }
        }
    }

    private mutating func processAddress(_ pose: BodyPose, ref: AddressRef, time: TimeInterval,
                                         events: inout [SwingEvent]) {
        let height = ref.bodyHeight
        let pelvisMove = SwingSignals.pelvis(pose, aspect: aspect)
            .map { SwingSignals.distance($0, ref.pelvis) / height } ?? 0
        if pelvisMove > thresholds.walkAwayDistance || time - addressSince > thresholds.maxAddressSeconds {
            events.append(.abandoned)
            resetToSetup()
            return
        }
        if let hands = SwingSignals.hands(pose, aspect: aspect),
           SwingSignals.distance(hands, ref.hands) / height > thresholds.takeawayDistance,
           pelvisMove < thresholds.stepDistance {
            beginSwing(from: ref, events: &events)
            return
        }
        // Keep the reference current while the golfer settles.
        if let fresh = stillAddress(at: time, strict: true) { address = fresh }
    }

    private mutating func beginSwing(from ref: AddressRef, events: inout [SwingEvent]) {
        let seen = recent.filter { $0.time >= ref.windowStart }
        var takeaway = ref.end
        for pose in seen where pose.time > ref.end {
            guard let hands = SwingSignals.hands(pose, aspect: aspect) else { continue }
            if SwingSignals.distance(hands, ref.hands) / ref.bodyHeight <= 0.02 { takeaway = pose.time } else { break }
        }
        swing = SwingProgress(ref: ref, poses: seen.filter { $0.time <= ref.end }, takeawayTime: takeaway,
                              lastPoseTime: ref.end, topTime: takeaway)
        phase = .swinging
        events.append(.swingStarted)
        // Poses seen since the address window belong to the swing.
        for pose in seen where pose.time > ref.end {
            advance(pose, events: &events)
            if phase != .swinging { return }
        }
    }

    // MARK: Swinging

    private mutating func processSwing(_ pose: BodyPose?, time: TimeInterval, events: inout [SwingEvent]) {
        guard let current = swing else {
            resetToSetup()
            return
        }
        guard let pose, SwingSignals.hands(pose, aspect: aspect) != nil else {
            if time - current.lastPoseTime > thresholds.swingDropoutSeconds {
                events.append(.abandoned)
                resetToSetup()
            }
            return
        }
        advance(pose, events: &events)
    }

    private mutating func advance(_ pose: BodyPose, events: inout [SwingEvent]) {
        guard var s = swing, let hands = SwingSignals.hands(pose, aspect: aspect) else { return }
        let time = pose.time
        s.poses.append(pose)
        s.lastPoseTime = time
        let ref = s.ref
        let away = SwingSignals.distance(hands, ref.hands) / ref.bodyHeight

        if !s.nearAddress, hands.y < s.topY {
            s.topY = hands.y
            s.topTime = time
        }

        if !s.reachedTop {
            if hands.y < topLine(ref) {
                s.reachedTop = true
            } else {
                // Back at address and still: a waggle or forward press.
                if away < 0.03 {
                    s.backAtAddressSince = s.backAtAddressSince ?? time
                } else {
                    s.backAtAddressSince = nil
                }
                let settled = s.backAtAddressSince.map { time - $0 >= 0.25 } ?? false
                if settled || time - s.takeawayTime > thresholds.maxTimeToTop {
                    swing = nil
                    // Only a real return to address is a waggle. A timeout means the
                    // golfer must settle again, or the same poses would restart it.
                    if settled, away < thresholds.takeawayDistance {
                        events.append(.swingCancelled)
                        if ref.strict {
                            // Start the next attempt from now, so the waggle just
                            // finished is not replayed into it.
                            var fresh = ref
                            fresh.end = time
                            fresh.windowStart = max(ref.windowStart, time - 0.5)
                            address = fresh
                            phase = .address
                        } else {
                            resetToSetup()
                        }
                    } else {
                        events.append(.abandoned)
                        resetToSetup()
                    }
                    return
                }
            }
        }

        if s.reachedTop, !s.nearAddress {
            if away < timing.impactRadius {
                s.nearAddress = true
                s.closest = away
                s.closestTime = time
            } else if time - s.topTime > thresholds.maxTimeFromTopToImpact {
                swing = nil
                events.append(.abandoned)
                resetToSetup()
                return
            }
        }

        if s.nearAddress, s.impactTime == nil {
            if away < s.closest {
                s.closest = away
                s.closestTime = time
            } else if away > s.closest + 0.1 || time - s.closestTime > 0.6 {
                s.impactTime = s.closestTime
            }
        }

        if let impact = s.impactTime {
            let sinceImpact = time - impact
            let restingHigh = sinceImpact > 0.3 && hands.y < ref.shoulderY
                && handsStill(s.poses, from: time - thresholds.finishStillSeconds, bodyHeight: ref.bodyHeight)
            if sinceImpact >= thresholds.finishAfterImpact || restingHigh {
                finish(s, events: &events)
                return
            }
        }
        swing = s
    }

    private mutating func finish(_ s: SwingProgress, events: inout [SwingEvent]) {
        let capture = SwingCapture(poses: s.poses, address: s.ref.pose, addressEnd: s.ref.end,
                                   aspect: aspect, hadAddress: s.ref.strict)
        if let positions = SwingPositions.find(capture, timing: timing) {
            events.append(.swingFinished(capture, positions))
        } else {
            events.append(.abandoned)
        }
        resetToSetup()
    }

    private func handsStill(_ poses: [BodyPose], from start: TimeInterval, bodyHeight: Double) -> Bool {
        let points = poses.filter { $0.time >= start }.compactMap { SwingSignals.hands($0, aspect: aspect) }
        return points.count >= 3 && SwingSignals.spread(points) / bodyHeight < 0.03
    }

    /// Hands above this height (image y) have reached the top of the swing.
    private func topLine(_ ref: AddressRef) -> CGFloat {
        ref.shoulderY + CGFloat(timing.topBelowShoulder * ref.bodyHeight)
    }

    private mutating func resetToSetup() {
        phase = .settingUp
        address = nil
        loose = nil
        swing = nil
        recent.removeAll()
    }

    // MARK: Helpers

    /// A still address over the last moment, or nil.
    private func stillAddress(at time: TimeInterval, strict: Bool) -> AddressRef? {
        let seconds = strict ? thresholds.addressStillSeconds : thresholds.looseStillSeconds
        let handsRange = strict ? thresholds.addressHandsRange : thresholds.looseRange
        let pelvisRange = strict ? thresholds.addressPelvisRange : thresholds.looseRange
        let window = recent.filter { $0.time >= time - seconds }
        guard window.count >= 4, let first = window.first, time - first.time >= seconds * 0.85,
              let mean = BodyPose.mean(window),
              let height = SwingSignals.bodyHeight(mean, aspect: aspect), height >= thresholds.minBodyHeight,
              let hands = SwingSignals.hands(mean, aspect: aspect),
              let pelvis = SwingSignals.pelvis(mean, aspect: aspect),
              let shoulders = SwingSignals.shoulders(mean, aspect: aspect) else { return nil }

        let handPoints = window.compactMap { SwingSignals.hands($0, aspect: aspect) }
        let pelvisPoints = window.compactMap { SwingSignals.pelvis($0, aspect: aspect) }
        guard handPoints.count * 5 >= window.count * 4,
              SwingSignals.spread(handPoints) / height < handsRange,
              SwingSignals.spread(pelvisPoints) / height < pelvisRange else { return nil }

        // Address posture, not just standing: hands low and together on the
        // grip, and from behind, bent over toward the ball.
        guard Double(hands.y - shoulders.y) / height > 0.2 else { return nil }
        if thresholds.requireHandsTogether, let l = SwingSignals.point(mean, .leftWrist, aspect: aspect),
           let r = SwingSignals.point(mean, .rightWrist, aspect: aspect),
           SwingSignals.distance(l, r) / height > 0.15 { return nil }
        if CameraAngleClassifier.classify(mean, aspect: aspect) == .downTheLine,
           let tilt = SwingSignals.spineAngle(mean, aspect: aspect), abs(tilt) < 15 { return nil }

        return AddressRef(pose: mean, hands: hands, pelvis: pelvis, shoulderY: shoulders.y, bodyHeight: height,
                          windowStart: first.time, end: time, strict: strict)
    }

    private func framingIssue(_ pose: BodyPose) -> FramingIssue? {
        if pose.joints[.leftAnkle] == nil && pose.joints[.rightAnkle] == nil { return .feetMissing }
        if !SwingSignals.hasHead(pose) { return .headMissing }
        if let height = SwingSignals.bodyHeight(pose, aspect: aspect), height < thresholds.minBodyHeight {
            return .tooFar
        }
        if let center = pose.joints[.root] ?? pose.joints[.neck], center.x < 0.05 || center.x > 0.95 {
            return .outOfFrame
        }
        return nil
    }

    private mutating func report(_ newIssue: FramingIssue, at time: TimeInterval, events: inout [SwingEvent]) {
        if issue != newIssue {
            issue = newIssue
            issueSince = noPoseSince ?? time
        }
        let delay = newIssue == .noGolfer ? thresholds.noGolferReportAfter : thresholds.framingReportAfter
        guard time - issueSince >= delay else { return }
        if let last = lastReported, last.issue == newIssue, time - last.time < thresholds.framingRepeat { return }
        lastReported = (newIssue, time)
        events.append(.framing(newIssue))
    }
}
