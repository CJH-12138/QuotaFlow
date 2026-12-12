import Foundation

private typealias JSON = [String: Any]

final class ClaudeReader {
    private let root: URL
    private let plan: URL
    private var transcripts: [URL: ClaudeTranscript] = [:]
    private let history = LineReader()
    var watchPaths: [URL] {
        [plan, root, root.appendingPathComponent("projects"), root.appendingPathComponent("history.jsonl")]
            + transcripts.sorted { $0.value.session.updated > $1.value.session.updated }.prefix(16).map(\.key)
    }
    private struct History: Decodable {
        let project: String
        let sessionId: String
        let timestamp: Double
    }
    private var entries = [String: History]()
    private var lastPlan: FileStamp?
    private var quota: Quota?

    init(root: URL, desktop: URL) {
        self.root = root
        plan = desktop.appendingPathComponent("plan-usage-history.json")
    }

    func collect(_ snapshot: inout Snapshot) {
        var failed = false
        func issue() { failed = true }
        defer { if failed { snapshot.issues[.claude] = "部分 Claude Code 记录无法读取" } }
        let index = root.appendingPathComponent("history.jsonl")
        if FileStamp(index) != nil {
            do {
                let decoder = JSONDecoder()
                try history.read(index, reset: { entries.removeAll() }) { bytes in
                    // Decode only project, session ID and time. Never use display/pastedContents.
                    guard let row = try? decoder.decode(History.self, from: Data(bytes)),
                          !row.sessionId.isEmpty, row.timestamp > 0, row.timestamp < 4_102_444_800_000 else { return }
                    entries[row.sessionId] = row
                }
            } catch { issue() }
        } else { entries.removeAll() }
        let projects = root.appendingPathComponent("projects")
        var files = Set<URL>()
        if FileManager.default.fileExists(atPath: projects.path),
           let enumerator = FileManager.default.enumerator(at: projects, includingPropertiesForKeys: [.isSymbolicLinkKey],
               options: .skipsHiddenFiles, errorHandler: { _, _ in issue(); return true }) {
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                let child = enumerator.level == 4 && url.deletingLastPathComponent().lastPathComponent == "subagents"
                guard enumerator.level == 2 || child, FileStamp(url) != nil else { continue }
                files.insert(url)
                let stream = transcripts[url] ?? ClaudeTranscript(url: url, child: child)
                transcripts[url] = stream
                do { try stream.read() } catch { issue() }
            }
        }
        transcripts = transcripts.filter { files.contains($0.key) }
        var sessions = [String: Session]()
        for stream in transcripts.values {
            let s = stream.session
            guard s.start != nil else { continue }
            if let current = sessions[s.id], current.updated >= s.updated { continue }
            sessions[s.id] = s
        }
        for (id, entry) in entries where sessions["claude:" + id] == nil {
            var s = Session()
            s.id = "claude:" + id
            s.source = .claude
            s.project = "Claude Code"
            s.projectID = "Claude Code"
            s.setDirectory(entry.project)
            s.hasTurnTiming = false
            s.historyOnly = true
            let date = Date(timeIntervalSince1970: entry.timestamp / 1000)
            s.log("仅有会话历史，未记录用量", date, .quiet)
            sessions[s.id] = s
        }
        snapshot.sessions += sessions.values.sorted { $0.id < $1.id }
        let stamp = FileStamp(plan)
        if stamp != lastPlan {
            quota = nil
            if let stamp {
                do {
                    guard stamp.size < 16_777_216 else { issue(); return }
                    let data = try Data(contentsOf: plan)
                    quota = try Self.planSnapshot(data)
                } catch { issue(); return }
            }
            lastPlan = stamp
        }
        snapshot.quotas[.claude] = quota
    }

    static func planSnapshot(_ data: Data) throws -> Quota? {
        struct Plan: Decodable {
            struct Sample: Decodable {
                struct Windows: Decodable { let fh: Double?; let sd: Double? }
                let t: Double
                let u: Windows
            }
            let samples: [Sample]
        }
        let samples = try JSONDecoder().decode(Plan.self, from: data).samples
        guard let sample = samples.max(by: { $0.t < $1.t }),
              sample.t > 0, sample.t < 4_102_444_800_000 else { return nil }
        let date = Date(timeIntervalSince1970: sample.t / 1000)
        let limits = [(300, sample.u.fh), (10080, sample.u.sd)].compactMap { minutes, pct -> Limit? in
            guard let pct, (0...100).contains(pct) else { return nil }
            return Limit(minutes: minutes, used: pct, resets: nil, expires: date.addingTimeInterval(Double(minutes) * 60))
        }
        guard !limits.isEmpty else { return nil }
        var result = Quota(date: date, limits: limits, plan: nil, credits: nil)
        for entry in samples where (0...4_000_000).contains(sample.t - entry.t) {
            let when = Date(timeIntervalSince1970:entry.t / 1000)
            let bucket = Int(entry.t / 60_000)
            for (minutes, value) in [(300,entry.u.fh),(10080,entry.u.sd)] {
                guard let value, (0...100).contains(value),
                      (result.trend[minutes]?[bucket]?.date ?? .distantPast) <= when else { continue }
                result.trend[minutes, default:[:]][bucket] = QuotaPoint(date:when, used:value, reset:nil)
            }
        }
        return result
    }
}

private final class ClaudeTranscript {
    private let url: URL
    private let file = LineReader()
    private let initial: Session
    private var messages = Set<String>()
    private var runningTools = Set<String>()
    private(set) var session: Session

    init(url: URL, child: Bool) {
        self.url = url
        var s = Session()
        s.source = .claude
        s.project = "Claude Code"
        s.projectID = "Claude Code"
        let stem = url.deletingPathExtension().lastPathComponent
        if child {
            let root = "claude:" + url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            s.id = root + ":" + stem
            s.parent = root
        } else { s.id = "claude:" + stem }
        initial = s
        session = s
    }

    func read() throws {
        try file.read(url, reset: { session = initial; messages.removeAll(); runningTools.removeAll() }) { bytes in
            guard let row = try? JSONSerialization.jsonObject(with: Data(bytes)) as? JSON,
                  let type = row["type"] as? String else { return }
            if type == "custom-title", let title = row["customTitle"] as? String {
                session.title = Privacy.clean(title, cap: 80)
                return
            }
            guard let stamp = row["timestamp"] as? String,
                  let date = try? Date.ISO8601FormatStyle().parse(stamp) else { return }
            session.setDirectory(row["cwd"] as? String)
            let message = row["message"] as? JSON
            let blocks = message?["content"] as? [JSON] ?? []
            switch type {
            case "user":
                let results = blocks.filter { $0["type"] as? String == "tool_result" }
                if !results.isEmpty {
                    guard session.phase.live else { return }
                    for result in results {
                        if let id = result["tool_use_id"] as? String { runningTools.remove(id) }
                    }
                    if runningTools.isEmpty { session.turn.returned(date, approval: session.phase == .waiting) }
                    session.log("工具执行结束", date, runningTools.isEmpty ? .thinking : session.phase)
                } else if row["isMeta"] as? Bool != true {
                    runningTools.removeAll()
                    session.turn = Turn(start: date)
                    session.start = date
                    session.steps = []
                    session.summary = ""
                    session.caption = ""
                    session.usage = Usage()
                    session.log("开始处理任务", date, .thinking)
                }
            case "assistant":
                guard let message else { return }
                if session.start == nil { session.start = date }
                if let name = message["model"] as? String, name != "<synthetic>" { session.model = name }
                if let raw = message["usage"] as? JSON, let id = message["id"] as? String,
                   messages.insert(id).inserted { record(raw, date) }
                var action = runningTools.isEmpty ? "正在处理" : "正在执行工具"
                var stage = runningTools.isEmpty ? Stage.thinking : (session.phase == .waiting ? .waiting : .working)
                for block in blocks {
                    switch block["type"] as? String {
                    case "text":
                        guard let text = block["text"] as? String else { continue }
                        session.summary = Privacy.clean(text, cap: 5000)
                        if session.caption.isEmpty { session.caption = String(session.summary.prefix(28)) }
                        action = "更新了任务进展"
                        stage = .working
                    case "thinking", "redacted_thinking":
                        if runningTools.isEmpty { stage = .thinking; action = "正在处理" }
                    case "tool_use":
                        if let id = block["id"] as? String { runningTools.insert(id) }
                        let name = block["name"] as? String
                        stage = name == "AskUserQuestion" || name == "ExitPlanMode" ? .waiting : .working
                        session.turn.startTool(at: date, approval: stage == .waiting)
                        action = stage == .waiting ? "等待你的回复" : "正在执行工具"
                    default: break
                    }
                }
                if !runningTools.isEmpty && session.phase == .waiting { stage = .waiting; action = "等待你的回复" }
                let stop = message["stop_reason"] as? String
                if stop == "end_turn" || stop == "stop_sequence" { stage = .done; action = "任务已完成" }
                if row["isApiErrorMessage"] as? Bool == true { stage = .failed; action = "请求失败" }
                if stage == .done || stage == .failed { session.closeTurn(stage, at: date) }
                session.log(action, date, stage)
            case "system" where row["subtype"] as? String == "turn_duration":
                session.closeTurn(.done, at: date)
                session.log("任务已完成", date, .done)
            default: break
            }
        }
    }

    private func record(_ raw: JSON, _ date: Date) {
        let counts = ["input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
            .map { raw[$0] as? Int ?? 0 }
        guard counts.allSatisfy({ (0...100_000_000).contains($0) }), counts.reduce(0,+) > 0 else { return }
        var value = Usage()
        value.cached = counts[2]
        value.written = counts[3]
        value.input = counts[0] + value.cached + value.written
        value.output = counts[1]
        value.total = value.input + value.output
        value.measure.count(input: value.input, cached: raw["cache_read_input_tokens"] as? Int,
                            written: raw["cache_creation_input_tokens"] as? Int, output: raw["output_tokens"] as? Int,
                            reasoning: nil, request: true)
        session.turn.measure(output: value.output, at: date)
        let hour = (raw["cache_creation"] as? JSON)?["ephemeral_1h_input_tokens"] as? Int ?? 0
        let model = session.model.isEmpty ? "未知" : session.model
        value.api = APIAmount(value, model: model, hourWrites: hour)
        session.record(value, at: date, model: model)
    }
}
