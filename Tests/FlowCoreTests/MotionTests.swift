import CoreGraphics
import XCTest
@testable import FlowCore

final class MotionTests: XCTestCase {
    func testNarrowBadgeKeepsWindowUnits() {
        XCTAssertEqual(Limit(minutes: 300, used: 50).compactLabel, "5h")
        XCTAssertEqual(Limit(minutes: 10080, used: 50).compactLabel, "7d")
        XCTAssertEqual(Limit(minutes: 90, used: 50).compactLabel, "90m")
        XCTAssertEqual(Limit(minutes: nil, used: 50).compactLabel, "额度")
    }

    func testPanelReversesFromItsCurrentPosition() {
        let p = IslandMotion.interpolate(from: 0, to: 1, fraction: 0.2)
        XCTAssertGreaterThan(p, 0)
        XCTAssertLessThan(p, 1)
        XCTAssertEqual(IslandMotion.interpolate(from: p, to: 0, fraction: 0), p)
        var previous = p
        for i in 1...110 {
            let value = IslandMotion.interpolate(from: p, to: 0, fraction: Double(i) / 100)
            XCTAssertTrue((0...previous).contains(value))
            previous = value
        }
        XCTAssertEqual(previous, 0)
    }

    func testOrbLandsInTheSelectedSlotEvenWhenCompactIsWider() {
        let compact = CGRect(x: 25, y: 8, width: 24, height: 24)
        let target = CGRect(x: 42, y: 291, width: 72, height: 72)
        XCTAssertEqual(IslandMotion.orb(from: compact, to: target, progress: 0), compact)
        XCTAssertEqual(IslandMotion.orb(from: compact, to: target, progress: 1), target)
        let mid = IslandMotion.orb(from: compact, to: target, progress: 0.5)
        XCTAssertEqual(mid.width, 48)
        XCTAssertEqual(mid.midY, (compact.midY + target.midY) / 2)
    }

    func testReattachingAndAppendingPreserveMarqueePosition() {
        var clock = LyricClock()
        func sample(_ t: Double, _ text: String = "正在检查", _ rate: Double = 34, _ session: String = "a") -> Double {
            clock.elapsed(session: session, text: text, distance: text.count == 4 ? 340 : 680, rate: rate, at: t)
        }
        XCTAssertEqual(sample(10), 0)
        XCTAssertEqual(sample(10.4), 0.4, accuracy: 0.0001)
        XCTAssertEqual(sample(10 + 10.75 + 3), 3)
        XCTAssertEqual(sample(24, "正在检查布局"), 3.25)
        XCTAssertEqual(sample(24, "正在检查布局", 68), 2)
        XCTAssertEqual(sample(25, "开始构建"), 0)
        XCTAssertEqual(sample(26, "开始构建", 34, "b"), 0)
    }
}
