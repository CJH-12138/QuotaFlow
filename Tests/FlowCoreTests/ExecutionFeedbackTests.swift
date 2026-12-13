import XCTest
@testable import FlowCore

final class ExecutionFeedbackTests: XCTestCase {
    private func session(_ id: String = "a", _ count: Int = 0, _ title: String? = nil) -> Session {
        var s = Session()
        s.id = id
        s.start = Date(timeIntervalSince1970: 100)
        s.executionTitle = title
        s.turn.work.tools = count
        return s
    }

    func testShortToolReturnsToThinkingBeforePulseEnds() {
        var f = ExecutionFeedback()
        f.update(session(), stage: .thinking, at: 0)
        f.update(session("a", 1, "命令"), stage: .working, at: 1)
        XCTAssertEqual(f.pulseUntil, 1.25)
        f.update(session("a", 1), stage: .thinking, at: 1.04)
        XCTAssertEqual(f.display(.thinking), .working)
        XCTAssertEqual(f.heldTitle, "命令")
        f.update(session("a", 1), stage: .thinking, at: 1.095)
        XCTAssertEqual(f.display(.thinking), .thinking)
        XCTAssertNil(f.heldTitle)
        XCTAssertEqual(f.deadline, 1.25)
        f.update(session("a", 1), stage: .thinking, at: 1.26)
        XCTAssertNil(f.deadline)
    }

    func testForegroundToBackgroundHandoffNeverFlashesPurple() {
        var f = ExecutionFeedback()
        f.update(session(), stage: .thinking, at: 0)
        f.update(session("a", 1, "命令"), stage: .working, at: 1)
        f.update(session("a", 1), stage: .thinking, at: 1.815)
        XCTAssertEqual(f.display(.thinking), .working)
        f.update(session("a", 1, "后台"), stage: .working, at: 1.829)
        XCTAssertNil(f.deadline)
        XCTAssertEqual(f.heldTitle, "后台")
        f.update(session("a", 1), stage: .thinking, at: 2.665)
        f.update(session("a", 1), stage: .thinking, at: 2.716)
        XCTAssertEqual(f.display(.thinking), .thinking)
    }

    func testBurstAndSingleWriteTool() {
        var f = ExecutionFeedback()
        f.update(session(), stage: .thinking, at: 0)
        f.update(session("a", 1), stage: .thinking, at: 1)
        XCTAssertEqual(f.display(.thinking), .thinking)
        XCTAssertEqual(f.pulseUntil, 1.25)
        f.update(session("a", 2, "命令"), stage: .working, at: 1.125)
        f.update(session("a", 2), stage: .thinking, at: 1.14)
        f.update(session("a", 3, "编辑"), stage: .working, at: 1.16)
        XCTAssertEqual(f.heldTitle, "编辑")
        XCTAssertEqual(f.deadline ?? 0, 1.41, accuracy: 0.001)
        f.update(session("a", 3, "编辑"), stage: .working, at: 1.42)
        XCTAssertNil(f.deadline)
        XCTAssertEqual(f.display(.working), .working)
    }

    func testSwitchTurnAndPriorityStatesCancelAllFeedback() {
        var f = ExecutionFeedback()
        f.update(session(), stage: .thinking, at: 0)
        f.update(session("a", 1, "命令"), stage: .working, at: 1)
        f.update(session("a", 1), stage: .thinking, at: 1.01)
        for stage in [Stage.waiting,.failed,.done,.stopped,.quiet,.idle] {
            var copy = f
            copy.update(session("a", 1), stage: stage, at: 1.02)
            XCTAssertNil(copy.deadline)
            XCTAssertNil(copy.heldTitle)
            XCTAssertEqual(copy.display(stage), stage)
        }
        var newTurn = session()
        newTurn.start = Date(timeIntervalSince1970: 200)
        for target in [session("b", 90), newTurn] {
            var copy = f
            copy.update(target, stage: .thinking, at: 1.02)
            XCTAssertNil(copy.deadline)
            XCTAssertNil(copy.heldTitle)
            XCTAssertEqual(copy.display(.thinking), .thinking)
        }
    }
}
