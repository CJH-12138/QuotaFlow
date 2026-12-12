import XCTest
import Foundation
import SQLite3
@testable import FlowCore

final class LocalSourcesTests: XCTestCase {
    private var home: URL!
    private var reader: LocalSources!
    private let manager = FileManager.default
    override func setUpWithError() throws {
        home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        reader = LocalSources(codexRoot: home.appendingPathComponent("codex"), home: home)
    }
    override func tearDownWithError() throws { try manager.removeItem(at: home) }

    private func file(_ name: String, _ text: String) throws {
        let url = home.appendingPathComponent(name)
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((text + "\n").utf8).write(to: url, options: .atomic)
    }

    private let user = #"{"type":"user","timestamp":"2026-12-12T01:01:01.111Z","cwd":"/Orbit","message":{"content":"private user prompt"}}"#
    private let response = #"{"type":"assistant","timestamp":"2026-12-12T01:01:02.111Z","cwd":"/Orbit","message":{"id":"m1","model":"claude-opus-5-5","stop_reason":"end_turn","content":[{"type":"thinking","thinking":"hidden"},{"type":"text","text":"任务已完成"}],"usage":{"input_tokens":100,"cache_read_input_tokens":200,"cache_creation_input_tokens":30,"cache_creation":{"ephemeral_1h_input_tokens":10},"output_tokens":10}}}"#

    func testClaudeHistoryAndIncrementalTranscript() throws {
        try file(".claude/history.jsonl", #"{"timestamp":1797020200000,"project":"/Orbit","sessionId":"one","display":"secret prompt"}"#)
        let before = try XCTUnwrap(reader.poll(force:true).sessions.first)
        XCTAssertTrue(before.historyOnly)
        XCTAssertEqual(before.project, "Orbit")
        XCTAssertTrue(before.summary.isEmpty)
        XCTAssertFalse(before.phase.live)
        let path = ".claude/projects/Orbit/one.jsonl"
        try file(path, user)
        let active = try XCTUnwrap(reader.poll(force:true).sessions.first)
        XCTAssertEqual(active.id, before.id)
        XCTAssertEqual(active.phase, .thinking)
        XCTAssertTrue(active.summary.isEmpty)
        let handle = try FileHandle(forWritingTo: home.appendingPathComponent(path))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((response + "\n" + response + "\n").utf8))
        try handle.close()
        let after = reader.poll(force:true)
        let s = try XCTUnwrap(after.sessions.first)
        XCTAssertEqual(after.sessions.count, 1)
        XCTAssertEqual(s.summary, "任务已完成")
        XCTAssertEqual(s.phase, .done)
        XCTAssertEqual(s.usage.total, 340)
        XCTAssertEqual(s.usage.api.dollars, 0.00082, accuracy: 0.0000001)
        XCTAssertEqual(s.usage.cached, 200)
        XCTAssertEqual(s.days.count, 1)
        XCTAssertEqual(reader.poll(force:true).sessions, after.sessions)
    }

    func testClaudeToolResultHandsBackToModel() throws {
        let path = ".claude/projects/Orbit/one.jsonl"
        let running = user + "\n" + #"{"type":"assistant","timestamp":"2026-12-12T01:01:02Z","message":{"content":[{"type":"tool_use","id":"a","name":"Read"}]}}"#
        try file(path, running)
        XCTAssertEqual(reader.poll(force:true).sessions.first?.phase, .working)
        let returned = running + "\n" + #"{"type":"user","timestamp":"2026-12-12T01:01:03Z","message":{"content":[{"type":"tool_result","tool_use_id":"a","content":"private"}]}}"#
        try file(path, returned)
        let active = try XCTUnwrap(reader.poll(force:true).sessions.first)
        XCTAssertEqual(active.phase, .thinking)
        XCTAssertTrue(active.summary.isEmpty)
        let question = #"{"type":"assistant","timestamp":"2026-12-12T01:01:04Z","message":{"content":[{"type":"tool_use","id":"b","name":"AskUserQuestion"}]}}"#
        try file(path, returned + "\n" + question)
        XCTAssertEqual(reader.poll(force:true).sessions.first?.phase, .waiting)
    }

    func testSameProjectAcrossSourcesAndSubagent() throws {
        try file(".claude/projects/Orbit/one.jsonl", user + "\n" + response)
        try file(".claude/projects/Orbit/one/subagents/agent-aa.jsonl", response)
        try file("codex/rollout-test.jsonl", """
        {"type":"session_meta","timestamp":"2026-12-12T01:00:00Z","payload":{"id":"one","cwd":"/Orbit"}}
        {"type":"event_msg","timestamp":"2026-12-12T01:00:01Z","payload":{"type":"task_started"}}
        """)
        let data = reader.poll(force:true)
        XCTAssertEqual(Set(data.sessions.map(\.id)).count,3)
        let ranked = data.ranked(Date())
        var board = SessionBoard()
        board.filter("/Orbit")
        board.refresh(ranked,now:Date(),indexing:false)
        XCTAssertEqual(board.filtered.count,2)
        XCTAssertEqual(board.children["claude:one"]?.count,1)
        board.refresh(ranked,now:Date(),indexing:false,source:.claude)
        XCTAssertEqual(board.filtered.map(\.id),["claude:one"])
        XCTAssertEqual(data.scoped(.claude).sessions.count,2)
        XCTAssertEqual(data.scoped(.codex).sessions.count,1)
    }

    func testClaudeQuotaIsolationAndExpiry() throws {
        let plan = "Library/Application Support/Claude/plan-usage-history.json"
        try file(plan, #"{"samples":[{"t":1797020200000,"u":{"fh":26,"sd":55}}]}"#)
        let data = reader.poll(force:true)
        XCTAssertNil(data.quota)
        XCTAssertNil(data.quotas[.antigravity])
        let quota = try XCTUnwrap(data.quotas[.claude])
        XCTAssertEqual(quota.limits.map(\.remaining),[74,45])
        XCTAssertFalse(quota.limits[0].valid(quota.date.addingTimeInterval(5*3600)))
        XCTAssertNil(quota.limits[0].resets)
        try file(plan, #"{"samples":[{"t":1797020200001,"u":{}}]}"#)
        XCTAssertNil(reader.poll(force:true).quotas[.claude])
    }

    private func sql(_ name: String, _ statement: String) throws {
        let path = home.appendingPathComponent(".gemini/" + name)
        try manager.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(path.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK)
    }

    func testGravitySummaryAndMetadata() throws {
        let id = UUID().uuidString
        let folder = "antigravity"
        let main = folder + "/conversation_summaries.db"
        try sql(main, """
        CREATE TABLE conversation_summaries(conversation_id,title,workspace_uris,status,killed,not_fully_idle,parent_conversation_id,step_count,last_modified_time,last_user_input_time,agent_name);
        INSERT INTO conversation_summaries VALUES ('\(id)','校验缓存','["file:///Orbit"]','CASCADE_RUN_STATUS_RUNNING',0,1,'',42,'2026-12-12 01:02:03.100+00:00','2026-12-12 01:00:00+00:00','');
        """)
        let rows = folder + "/conversations/" + id + ".db"
        func varint(_ number: Int) -> [UInt8] {
            var v = number, bytes = [UInt8]()
            while v >= 128 { bytes.append(UInt8(v & 127) | 128); v >>= 7 }
            return bytes + [UInt8(v)]
        }
        let timestamp = [UInt8(8)] + varint(1797037300)
        let usage: [UInt8] = [8] + varint(1535) + [16,100,24,50,40,25]
        var meta: [UInt8] = [10, UInt8(timestamp.count)] + timestamp
        meta += [74, UInt8(usage.count)] + usage
        meta += [88] + varint(1535)
        let hex = meta.map { String(format:"%02x",$0) }.joined()
        try sql(rows, """
        CREATE TABLE steps(idx,step_type,metadata);
        INSERT INTO steps VALUES(1,15,X'\(hex)'),(2,23,X'\(hex)'),(3,15,X'4affff');
        """)
        let snap = reader.poll(force:true)
        let session = try XCTUnwrap(snap.sessions.first)
        XCTAssertNil(snap.issues[.antigravity])
        XCTAssertEqual(session.source,.antigravity)
        XCTAssertEqual(session.project,"Orbit")
        XCTAssertEqual(session.usage.total,175)
        XCTAssertEqual(session.usage.api.dollars,0.00105375,accuracy:0.0000001)
        XCTAssertEqual(session.phase,.working)
        XCTAssertNil(snap.quotas[.antigravity])
        try sql(main,"UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_THINKING';")
        XCTAssertEqual(reader.poll(force:true).sessions.first?.phase, .thinking)
        try sql(main,"UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE',not_fully_idle=0;")
        let idle = try XCTUnwrap(reader.poll(force:true).sessions.first)
        XCTAssertEqual(idle.phase,.idle)
        XCTAssertEqual(idle.days,session.days)
        XCTAssertFalse(manager.fileExists(atPath: home.appendingPathComponent(".gemini/"+rows+"-wal").path))
    }

    func testDSHUsageAndIncrementalReload() throws {
        let binary = try XCTUnwrap(["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/usr/bin/zstd"]
            .first(where: manager.isExecutableFile(atPath:)))
        let source = "fixture.jsonl"
        try file(source, """
        {"type":"session","createdAt":1797020200000,"version":4,"id":"s","cwd":"/Orbit"}
        {"type":"turn/start","time":1797020201000,"data":{}}
        {"type":"request/header","time":1797020202000,"data":{"reason":"unused"}}
        {"type":"request/context","time":1797020203000,"data":{"model":"unpriced","contextWindow":1000}}
        {"type":"assistant/message","time":1797020204000,"data":{"usage":{"inputTokens":50,"outputTokens":50,"cacheReadTokens":120,"cacheWriteTokens":30,"totalTokens":250}}}
        {"type":"turn/end","time":1797020206000,"data":{"reason":{"kind":"completed"}}}
        """)
        let destination = home.appendingPathComponent(".dsh/sessions/sample/test.v4.jsonl.zstd")
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories:true)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath:binary)
        proc.arguments = ["-q",home.appendingPathComponent(source).path,"-o",destination.path]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus,0)
        let data = reader.poll()
        XCTAssertNil(data.issues[.dsh])
        let s = try XCTUnwrap(data.scoped(.dsh).sessions.first)
        XCTAssertEqual(s.phase,.done)
        XCTAssertEqual(s.usage.cacheRatio,0.6)
        XCTAssertEqual(s.usage.ordinary,50)
        XCTAssertEqual(s.usage.api.unknown,250)
        XCTAssertEqual(s.turn.occupancy,0.25)
        XCTAssertEqual(s.usage,reader.poll(force:true).scoped(.dsh).sessions.first?.usage)
        try manager.removeItem(at:destination)
        XCTAssertTrue(reader.poll(force:true).scoped(.dsh).sessions.isEmpty)
    }

    func testClaudeQuotaChangeWithoutGuessingReset() throws {
        let samples = (0...6).map { ["t": 1_797_020_200_000 + 600_000*$0, "u":["fh":2*$0]] as [String:Any] }
        let data = try JSONSerialization.data(withJSONObject:["samples":samples])
        let q = try XCTUnwrap(try ClaudeReader.planSnapshot(data))
        var snapshot = Snapshot()
        snapshot.quotas[.claude] = q
        let forecast = snapshot.forecast(q.limits[0],source:.claude,now:q.date)
        XCTAssertEqual(forecast.halfHour,6)
        XCTAssertEqual(forecast.hour,12)
        XCTAssertNil(forecast.exhaustion)
    }

    func testLocalMultiReadWhenRequested() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["QUOTAFLOW_READ_CHECK"] == "1")
        var data = Snapshot()
        let userHome = manager.homeDirectoryForCurrentUser
        let claude = ClaudeReader(root:userHome.appendingPathComponent(".claude"),desktop:userHome.appendingPathComponent("Library/Application Support/Claude"))
        let gravity = GravityReader(gemini:userHome.appendingPathComponent(".gemini"))
        let start = Date()
        claude.collect(&data)
        gravity.collect(&data)
        DSHReader(home:userHome).collect(&data)
        let end = Date()
        for tool in [AgentSource.claude,.antigravity,.dsh] {
            let part = data.scoped(tool)
            let total = part.sessions.flatMap { $0.days.values }.reduce(Usage(),+)
            print(tool.rawValue,"records",part.sessions.count,"history",part.sessions.filter(\.historyOnly).count,"token",total.total,"unknown",total.api.unknown,"quota",part.quotas.count,"issues",part.issues.count)
        }
        var second = Snapshot()
        gravity.collect(&second)
        print("Other tools load",end.timeIntervalSince(start),"refresh",Date().timeIntervalSince(end))
        XCTAssertTrue(data.issues.isEmpty)
        XCTAssertEqual(Set(data.sessions.map(\.id)).count,data.sessions.count)
    }
}
