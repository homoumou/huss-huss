import XCTest
@testable import GolfSwingCoach

final class ArmTriangleTests: XCTestCase {
    func testTriangleRunsFromTheHandsToBothElbows() throws {
        let pose = BodyPose(time: 0, joints: [.leftWrist: CGPoint(x: 0.40, y: 0.10), .rightWrist: CGPoint(x: 0.42, y: 0.12),
                                              .leftElbow: CGPoint(x: 0.50, y: 0.25), .rightElbow: CGPoint(x: 0.36, y: 0.26)],
                            confidence: [:])
        let line = try XCTUnwrap(OverlayLine.armTriangle(pose))
        guard case let .polygon(points) = line.shape else { return XCTFail("not a polygon") }
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0].x, 0.41, accuracy: 1e-9)
        XCTAssertEqual(points[0].y, 0.11, accuracy: 1e-9)
        XCTAssertEqual(Set(points.dropFirst().map(\.x)), [0.50, 0.36])
    }

    func testNoTriangleWithoutBothElbows() {
        let pose = BodyPose(time: 0, joints: [.leftWrist: CGPoint(x: 0.4, y: 0.1), .leftElbow: CGPoint(x: 0.5, y: 0.25)],
                            confidence: [:])
        XCTAssertNil(OverlayLine.armTriangle(pose))
        XCTAssertNil(OverlayLine.armTriangle(nil))
    }

    func testShownAroundTheTopDownTheLineOnly() throws {
        let a = try XCTUnwrap(SyntheticSwing().analysis())
        XCTAssertEqual(a.angle, .downTheLine)
        let window = try XCTUnwrap(a.armTriangleWindow)
        let p3 = try XCTUnwrap(a.mark(.p3)).time, p4 = try XCTUnwrap(a.mark(.p4)).time
        let p5 = try XCTUnwrap(a.mark(.p5)).time, p1 = try XCTUnwrap(a.mark(.p1)).time
        let p7 = try XCTUnwrap(a.mark(.p7)).time
        for t in [p3, p4, p5] { XCTAssertTrue(window.contains(t)) }
        XCTAssertFalse(window.contains(p1))
        XCTAssertFalse(window.contains(p7))

        var faceOn = SyntheticSwing()
        faceOn.view = .faceOn
        XCTAssertNil(try XCTUnwrap(faceOn.analysis()).armTriangleWindow)
    }

    func testLiveTriangleOnlyWithTheHandsUp() {
        var joints: [Joint: CGPoint] = [.neck: CGPoint(x: 0.4, y: 0.35),
                                        .leftElbow: CGPoint(x: 0.5, y: 0.3), .rightElbow: CGPoint(x: 0.36, y: 0.31),
                                        .leftWrist: CGPoint(x: 0.42, y: 0.2), .rightWrist: CGPoint(x: 0.42, y: 0.2)]
        XCTAssertNotNil(OverlayLine.liveArmTriangle(BodyPose(time: 0, joints: joints, confidence: [:])))
        joints[.leftWrist] = CGPoint(x: 0.45, y: 0.55)
        joints[.rightWrist] = CGPoint(x: 0.45, y: 0.55)
        XCTAssertNil(OverlayLine.liveArmTriangle(BodyPose(time: 0, joints: joints, confidence: [:])))
    }
}
