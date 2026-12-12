import XCTest
@testable import FlowCore

final class LiveMetricsTests: XCTestCase {
    let now = Date(timeIntervalSince1970:1_790_000_000)
    func request(_ input:Int, _ read:Int) -> Usage {
        Usage(["input_tokens":input,"cached_input_tokens":read,"output_tokens":10])
    }
    func testLastRequestsAndCompression() {
        var history = CacheHistory()
        history.add(request(900,900))
        XCTAssertNil(history.ratio(5))
        history.compact(now)
        for _ in 0..<4 { history.add(request(25,0)) }
        XCTAssertEqual(history.before,1)
        XCTAssertEqual(history.after,0)
        XCTAssertEqual(history.ratio(5),0.9)
        for _ in 0..<6 { history.add(request(25,0)) }
        XCTAssertEqual(history.ratio(10),0)
        XCTAssertEqual(history.requests.count,10)
        history.add(Usage(["input_tokens":20]))
        XCTAssertNil(history.ratio(1))
        XCTAssertNil(history.ratio(10))
    }

    func testWindowAndHours() {
        var s = Session()
        for second in [-300,-299,0,1] {
            s.record(request(100,10),at:now.addingTimeInterval(Double(second)),model:"test")
        }
        var snap = Snapshot()
        snap.sessions=[s]
        XCTAssertEqual(snap.recentUsage(now).total,220)
        XCTAssertEqual(snap.recentUsage(now.addingTimeInterval(302)).total,0)
        let report = snap.insights(from:now.addingTimeInterval(-300),to:now.addingTimeInterval(1),now:now)
        XCTAssertEqual(report.hours.values.reduce(0,+),440)
    }

    func testQuotaBudgetAndPreviousCycles() throws {
        var s = Session()
        let reset = now.addingTimeInterval(7200)
        let current = Limit(minutes:300,used:80,resets:reset)
        for i in 0...6 {
            s.track(Limit(minutes:300,used:80-Double(i*4),resets:reset),date:now.addingTimeInterval(-600*Double(i)))
        }
        var snap = Snapshot()
        snap.quota=Quota(date:now,limits:[current])
        let earlier = Limit(minutes:300,used:25,resets:reset.addingTimeInterval(-18000))
        var amount = APIAmount()
        amount.dollars=25
        amount.priced=120
        s.samples[try XCTUnwrap(Cycle(earlier))] = Sample(amount:amount,lowest:0,highest:25)
        snap.sessions=[s]
        let forecast = snap.forecast(current,source:.codex,now:now)
        XCTAssertEqual(forecast.budget,10)
        XCTAssertEqual(forecast.sampleCount,7)
        XCTAssertEqual(forecast.hourlyRate,24)
        XCTAssertEqual(snap.priorCycles(current).first?.1.total,100)
        snap.indexing=true
        XCTAssertNil(snap.priorCycles(current).first?.1.total)
    }
}
