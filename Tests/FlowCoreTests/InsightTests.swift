import Foundation
import XCTest
@testable import FlowCore

final class InsightTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1797048000)
    func value(_ n: Int, _ hit: Int, _ write: Int = 0) -> Usage {
        var v = Usage(["input_tokens":n, "cached_input_tokens":hit, "cache_write_input_tokens":write,
                       "output_tokens":20, "reasoning_output_tokens":4])
        v.api = APIAmount(v, model:"gpt-6.2-astra")
        return v
    }
    func testWeightedHitsAndMissingSamples() throws {
        let v = value(100,90) + value(900,0,100)
        XCTAssertEqual(v.cacheRatio,0.09)
        XCTAssertEqual(v.requestHitRatio,0.5)
        XCTAssertEqual(v.measure.reasoning,8)
        XCTAssertEqual(v.averageRequest,520)
        XCTAssertEqual(v.ordinary,810)
        XCTAssertEqual(v.api.dollars,v.api.readCost + v.api.writeCost + v.api.inputCost + v.api.outputCost,accuracy:0.0000001)
        XCTAssertLessThan(value(100,0,100).api.cacheSavings,0)
        let missing = Usage(["input_tokens":300])
        XCTAssertNil(missing.cacheRatio)
        XCTAssertNil(missing.requestHitRatio)
        XCTAssertNil((v+missing).ordinary)
        XCTAssertEqual((v+missing).cacheRatio,0.09)
        XCTAssertEqual((v+missing).requestHitRatio,0.5)
        XCTAssertEqual((v+value(20,300)).cacheRatio,0.09)
        XCTAssertNil(Usage.delta(v, from:Usage()).requestHitRatio)
    }
    func task(_ id: String, _ state: Stage, _ project: String = "/A/demo") -> Session {
        var s = Session()
        s.id = id
        s.project = "demo"
        s.projectID = project
        s.start = now.addingTimeInterval(-90)
        s.phase = state
        s.updated = now
        return s
    }
    func testNestedWorkspacesAndDateRange() throws {
        var a = task("a",.working), b = task("b",.waiting,"/B/demo"), c = task("c",.working,"/C/child")
        c.parent = a.id
        a.record(value(100,20), at:now, model:"one")
        a.record(value(10,10), at:now.addingTimeInterval(-86400), model:"two")
        b.record(value(200,180), at:now, model:"two")
        c.record(value(500,400), at:now, model:"one")
        var snap = Snapshot()
        snap.sessions = [a,b,c]
        let data = snap.filtered(project:a.projectID).insights(from:now,to:now,now:now)
        XCTAssertEqual(data.children.total,520)
        XCTAssertEqual(data.usage.total,640)
        XCTAssertEqual(data.models["one"]?.total,640)
        XCTAssertEqual(data.live,1)
        XCTAssertEqual(data.waiting,0)
        XCTAssertEqual(data.projects[a.projectID]?.total,640)
        XCTAssertEqual(snap.filtered(project:a.projectID,sessionID:"a").sessions.count,1)
        XCTAssertEqual(snap.aggregate(1,ending:now).projects["/B/demo"],220)
        XCTAssertEqual(a.lifetime.total,150)
    }
    func testTurnMeasurementsAndSettlement() throws {
        var s = task("a",.done)
        s.turn = Turn(start:s.start)
        s.turn.measure(output:100, at:now.addingTimeInterval(-80))
        s.turn.startTool(at:now.addingTimeInterval(-80))
        s.turn.returned(now.addingTimeInterval(-25))
        s.turn.startTool(at:now.addingTimeInterval(-25),approval:true)
        s.turn.returned(now.addingTimeInterval(-5),approval:true)
        s.turn.measure(output:200,at:now)
        XCTAssertEqual(s.turn.lastRate,40)
        XCTAssertEqual(s.turn.averageRate,20)
        s.record(value(100,70),at:now,model:"gpt-6.2-astra")
        s.closeTurn(.done,at:now)
        s.closeTurn(.done,at:now)
        let work = try XCTUnwrap(s.outcomes.values.first)
        XCTAssertEqual(work.mean,90)
        XCTAssertEqual(work.turns,1)
        XCTAssertEqual(work.toolSeconds,55)
        XCTAssertEqual(work.waitSeconds,20)
        XCTAssertEqual(work.meanCost,s.usage.api.dollars)
    }
    func testForecastRejectsSparseResetStaleAndUnstableIntervals() throws {
        let reset = now.addingTimeInterval(7200)
        func calculate(_ readings: [Double], stale: Double = 0, split: Bool = false) -> Forecast {
            var snap = Snapshot()
            var s = task("a",.working)
            for (offset,used) in readings.reversed().enumerated() {
                s.track(Limit(minutes:300,used:used,resets:split && offset > 1 ? now : reset), date:now.addingTimeInterval(-600*Double(offset)))
            }
            let limit = Limit(minutes:300,used:readings.last!,resets:reset)
            snap.sessions = [s]
            snap.quota = Quota(date:now,limits:[limit])
            return snap.forecast(limit,source:.codex,now:now.addingTimeInterval(stale))
        }
        let samples: [Double] = [56,60,64,68,72,76,80]
        let forecast = calculate(samples)
        XCTAssertEqual(forecast.halfHour,12)
        XCTAssertEqual(forecast.hour,24)
        XCTAssertEqual(forecast.risk,true)
        XCTAssertEqual(forecast.exhaustion,now.addingTimeInterval(3000))
        XCTAssertNil(calculate(samples,stale:601).risk)
        XCTAssertNil(calculate(samples,split:true).risk)
        XCTAssertNil(calculate([50,52]).risk)
        XCTAssertNil(calculate([5,30,40,50,51,52,53]).risk)
        XCTAssertNil(calculate([5,10,15,20,1,2,3]).risk)
    }
    func testHandoffOnlyAfterCompletionInSelectedScope() throws {
        var board = SessionBoard()
        let a = task("a",.working), b = task("b",.thinking), c = task("c",.waiting)
        var outside = task("outside",.waiting,"/B/demo"), stale = task("stale",.working)
        stale.updated = now.addingTimeInterval(-720)
        var other = task("other",.waiting)
        other.source = .claude
        outside.start = now.addingTimeInterval(-120)
        board.filter(a.projectID,restore:a.id)
        func refresh(_ items: [Session]) { board.refresh(items + [outside,stale,other],now:now,indexing:false,source:.codex) }
        refresh([c,a,b])
        XCTAssertNil(board.successor(after:a.id,now:now))
        for state in [Stage.done,.failed,.stopped] {
            refresh([task("a",state),b,c])
            XCTAssertEqual(board.successor(after:a.id,now:now,preferred:[b.id])?.id,c.id)
            refresh([task("a",state),b,task("d",.working)])
            XCTAssertEqual(board.successor(after:a.id,now:now,preferred:["d"])?.id,"d")
            refresh([task("a",state)])
            XCTAssertNil(board.successor(after:a.id,now:now))
        }
    }
}
