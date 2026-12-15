import XCTest
@testable import GolfSwingCoach

final class PoseGeometryTests: XCTestCase {
    func testAngleFromVertical() {
        // b straight above a (y is down).
        XCTAssertEqual(PoseGeometry.angleFromVertical(CGPoint(x: 0.5, y: 0.8), CGPoint(x: 0.5, y: 0.2), aspect: 1), 0, accuracy: 0.001)
        // 45° lean to +x in square space.
        XCTAssertEqual(PoseGeometry.angleFromVertical(.zero.offset(0, 1), .zero.offset(1, 0), aspect: 1), 45, accuracy: 0.001)
    }

    func testAspectCorrection() {
        // In a 9:16 image, dx 0.5 normalized is 0.28 of height: less than 45°.
        let angle = PoseGeometry.angleFromHorizontal(CGPoint(x: 0, y: 1), CGPoint(x: 0.5, y: 0.5), aspect: 9.0 / 16.0)
        XCTAssertEqual(angle, atan2(0.5, 0.5 * 9 / 16) * 180 / .pi, accuracy: 0.001)
    }

    func testJointAngleStraightAndRight() {
        XCTAssertEqual(PoseGeometry.jointAngle(CGPoint(x: 0, y: 0), vertex: CGPoint(x: 1, y: 0), CGPoint(x: 2, y: 0), aspect: 1), 180, accuracy: 0.001)
        XCTAssertEqual(PoseGeometry.jointAngle(CGPoint(x: 0, y: 0), vertex: CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), aspect: 1), 90, accuracy: 0.001)
    }

    func testMapToViewFillCropsSides() {
        // 1080x1920 image filling a 400x400 view: width is cropped.
        let p = mapToView(CGPoint(x: 0.5, y: 0.5), imageSize: CGSize(width: 1080, height: 1920),
                          viewSize: CGSize(width: 400, height: 400), fit: .fill)
        XCTAssertEqual(p.x, 200, accuracy: 0.001)
        XCTAssertEqual(p.y, 200, accuracy: 0.001)
        let top = mapToView(CGPoint(x: 0, y: 0), imageSize: CGSize(width: 1080, height: 1920),
                            viewSize: CGSize(width: 400, height: 400), fit: .fit)
        XCTAssertEqual(top.y, 0, accuracy: 0.001)
        XCTAssertEqual(top.x, 200 - 400 * 1080 / 1920 / 2, accuracy: 0.001)
    }

    func testPoseBufferKeepsNewestInOrder() {
        var buffer = PoseBuffer(capacity: 3)
        for i in 0..<5 { buffer.append(BodyPose(time: Double(i), joints: [:], confidence: [:])) }
        XCTAssertEqual(buffer.poses.map(\.time), [2, 3, 4])
    }

    func testPoseRoundTripsThroughJSON() throws {
        let pose = BodyPose(time: 1.5, joints: [.leftWrist: CGPoint(x: 0.2, y: 0.3)], confidence: [.leftWrist: 0.9])
        let data = try JSONEncoder().encode(pose)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("leftWrist"))
        XCTAssertEqual(try JSONDecoder().decode(BodyPose.self, from: data), pose)
    }
}

private extension CGPoint {
    func offset(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: x + dx, y: y + dy) }
}
