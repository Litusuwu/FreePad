import XCTest
@testable import FreePad

final class PinchDetectorTests: XCTestCase {
    /// `n` dedos en círculo de radio `r` alrededor de (cx, cy).
    private func fingers(_ n: Int, r: CGFloat, cx: CGFloat = 0.5, cy: CGFloat = 0.5) -> [CGPoint] {
        (0 ..< n).map { i in
            let a = CGFloat(i) / CGFloat(n) * 2 * .pi
            return CGPoint(x: cx + r * cos(a) / 1.45, y: cy + r * sin(a))
        }
    }

    private func run(_ frames: [[CGPoint]], sensitivity: Double = 0.5) -> [PinchRecognizer.Gesture] {
        var rec = PinchRecognizer()
        rec.sensitivity = sensitivity
        var out: [PinchRecognizer.Gesture] = []
        for (i, f) in frames.enumerated() {
            if let g = rec.process(points: f, time: Double(i) * 0.01) { out.append(g) }
        }
        return out
    }

    func testFiveFingerPinchIn() {
        let frames = stride(from: 0.30, through: 0.12, by: -0.01).map { fingers(5, r: CGFloat($0)) }
        XCTAssertEqual(run(frames), [.pinchIn])
    }

    func testFourFingerPinchIn() {
        let frames = stride(from: 0.30, through: 0.10, by: -0.01).map { fingers(4, r: CGFloat($0)) }
        XCTAssertEqual(run(frames), [.pinchIn])
    }

    func testThreeFingersNeverTrigger() {
        let frames = stride(from: 0.30, through: 0.05, by: -0.01).map { fingers(3, r: CGFloat($0)) }
        XCTAssertEqual(run(frames), [])
    }

    func testPinchToleratesLosingOneFinger() {
        var frames = stride(from: 0.30, through: 0.24, by: -0.01).map { fingers(4, r: CGFloat($0)) }
        frames.append(contentsOf: stride(from: 0.23, through: 0.10, by: -0.01).map { Array(fingers(4, r: CGFloat($0)).prefix(3)) })
        XCTAssertEqual(run(frames), [.pinchIn])
    }

    func testFiveFingerSpreadOut() {
        let frames = stride(from: 0.12, through: 0.30, by: 0.01).map { fingers(5, r: CGFloat($0)) }
        XCTAssertEqual(run(frames), [.spreadOut])
    }

    func testFourFingerSwipeIsIgnored() {
        let frames = stride(from: 0.2, through: 0.8, by: 0.02).map { fingers(5, r: 0.2, cx: CGFloat($0)) }
        XCTAssertEqual(run(frames), [])
    }

    func testTwoFingersNeverTrigger() {
        let frames = stride(from: 0.30, through: 0.05, by: -0.01).map { fingers(2, r: CGFloat($0)) }
        XCTAssertEqual(run(frames), [])
    }

    func testFiresOncePerGestureAndResetsAfterLift() {
        var frames = stride(from: 0.30, through: 0.10, by: -0.01).map { fingers(5, r: CGFloat($0)) }
        frames.append(contentsOf: Array(repeating: [CGPoint](), count: 50))   // dedos fuera ~0.5 s
        frames.append(contentsOf: stride(from: 0.30, through: 0.10, by: -0.01).map { fingers(5, r: CGFloat($0)) })
        XCTAssertEqual(run(frames), [.pinchIn, .pinchIn])
    }

    func testFingerCountChangeDoesNotFakeAPinch() {
        // 5 dedos quietos y luego se levanta uno: el centro y la separación cambian de golpe
        var frames = Array(repeating: fingers(5, r: 0.25), count: 5)
        frames.append(contentsOf: Array(repeating: Array(fingers(5, r: 0.25).prefix(4)), count: 5))
        XCTAssertEqual(run(frames), [])
    }

    func testSmallMovementBelowThresholdIgnored() {
        let frames = stride(from: 0.30, through: 0.26, by: -0.01).map { fingers(5, r: CGFloat($0)) }
        XCTAssertEqual(run(frames), [])
    }
}
