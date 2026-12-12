import Foundation

/// Harness v4 stores zstd-compressed JSONL. Decode only public status and numeric fields.
final class DSHReader {
    private let root: URL
    private var cache = [URL:(FileStamp,Session)]()
    init(home: URL) { root = home.appendingPathComponent(".dsh/sessions") }

    var watchPaths: [URL] {
        [root] + cache.sorted { $0.value.0.modified > $1.value.0.modified }.prefix(10).map(\.key)
    }

    private struct Row: Decodable {
        struct Payload: Decodable {
            struct Tokens: Decodable {
                let inputTokens: Int?, outputTokens: Int?, cacheReadTokens: Int?, cacheWriteTokens: Int?, totalTokens: Int?
            }
            struct Todo: Decodable { let status: String? }
            struct Reason: Decodable {
                let kind: String?
                enum Keys: CodingKey { case kind }
                init(from decoder: Decoder) throws {
                    // request/header.reason is a string; only turn/end carries a reason object.
                    if (try? decoder.singleValueContainer().decode(String.self)) != nil { kind = nil; return }
                    kind = try decoder.container(keyedBy: Keys.self).decodeIfPresent(String.self, forKey: .kind)
                }
            }
            let title: String?, model: String?, contextWindow: Int?, usage: Tokens?, todos: [Todo]?, reason: Reason?
        }
        let type: String, id: String?, cwd: String?, version: Int?, time: Double?, createdAt: Double?, data: Payload?
    }

    func collect(_ snapshot: inout Snapshot) {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { cache.removeAll(); return }
        var kept = Set<URL>(), sessions = [String: Session]()
        var issue: String?
        guard let files = manager.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
            options: .skipsHiddenFiles, errorHandler: { _, _ in issue = "部分 DSH 目录不可读"; return true }) else {
            snapshot.issues[.dsh] = "无法读取 DSH 会话目录"; return
        }
        for case let url as URL in files where url.lastPathComponent.hasSuffix(".v4.jsonl.zstd") {
            guard let stamp = FileStamp(url), stamp.size > 0 else { continue }
            kept.insert(url)
            if cache[url]?.0 != stamp {
                do { cache[url] = (stamp, try Self.read(url)) }
                catch CocoaError.fileNoSuchFile { issue = "缺少本机 zstd 解压工具" }
                catch { issue = "部分 DSH 记录不完整，等待更新" }
            }
            if let item = cache[url]?.1, !item.steps.isEmpty,
               sessions[item.id].map({ $0.updated < item.updated }) ?? true { sessions[item.id] = item }
        }
        cache = cache.filter { kept.contains($0.key) }
        snapshot.sessions += sessions.values.sorted { $0.id < $1.id }
        snapshot.issues[.dsh] = issue
    }

    private static func read(_ url: URL) throws -> Session {
        guard let binary = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/usr/bin/zstd"]
            .first(where: FileManager.default.isExecutableFile(atPath:)) else { throw CocoaError(.fileNoSuchFile) }
        let pipe = Pipe(), task = Process()
        task.executableURL = URL(fileURLWithPath: binary)
        task.arguments = ["-d", "-q", "-c", "--memory=128MB", "--", url.path]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        defer {
            try? pipe.fileHandleForReading.close()
            if task.isRunning { task.terminate() }
            task.waitUntilExit()
        }
        var buffer = Data(), session = Session()
        let decoder = JSONDecoder()
        session.source = .dsh
        session.project = "DSH"
        session.projectID = "DSH"
        func consume(_ line: Data) throws {
            guard !line.isEmpty else { return }
            let row = try decoder.decode(Row.self, from: line)
            guard let time = row.time ?? row.createdAt, (1...4_102_444_800_000).contains(time) else { return }
            let date = Date(timeIntervalSince1970: time/1000)
            let data = row.data
            switch row.type {
            case "session":
                guard row.version == 4, let id = row.id else { throw CocoaError(.fileReadCorruptFile) }
                session.id = "dsh:" + id
                session.setDirectory(row.cwd)
            case "session/title":
                if let title = data?.title { session.title = Privacy.clean(title, cap: 80) }
            case "turn/start":
                session.start = date
                session.turn = Turn(start: date)
                session.usage = Usage()
                session.steps.removeAll()
                session.log("开始处理任务", date, .thinking)
            case "step/start": session.turn.beginRequest(date)
            case "request/context":
                if let model = data?.model { session.model = model }
                session.turn.capacity = data?.contextWindow
            case "assistant/message":
                guard let u = data?.usage, let input = u.inputTokens, let output = u.outputTokens,
                      let total = u.totalTokens, total > 0 else { return }
                let read = u.cacheReadTokens ?? 0, write = u.cacheWriteTokens ?? 0
                guard [input,output,read,write].allSatisfy({ (0...100_000_000).contains($0) }),
                      input + output + read + write == total else { throw CocoaError(.fileReadCorruptFile) }
                var v = Usage()
                v.input = input + read + write
                v.output = output
                v.cached = read
                v.written = write
                v.total = total
                v.measure.count(input: v.input, cached: u.cacheReadTokens, written: u.cacheWriteTokens,
                                output: output, reasoning: nil, request: true)
                v.api = APIAmount(v, model: session.model)
                session.turn.measure(output: output, at: date)
                session.turn.context = total
                session.record(v, at: date, model: session.model)
                session.log("已生成回复", date, .working)
            case "tool/call":
                session.turn.startTool(at: date)
                session.log("正在执行工具", date, .working)
            case "tool/result":
                session.turn.returned(date)
                session.log("工具执行结束", date, .thinking)
            case "todo/write":
                if let todos = data?.todos {
                    session.turn.plannedSteps = todos.count
                    session.turn.completedSteps = todos.filter { $0.status == "completed" }.count
                }
            case "turn/end":
                let stage: Stage = data?.reason?.kind == "completed" ? .done :
                    (data?.reason?.kind == "error" ? .failed : .stopped)
                session.closeTurn(stage, at: date)
                session.log(stage.rawValue, date, stage)
            default: break
            }
        }
        while let block = try pipe.fileHandleForReading.read(upToCount: 65_536), !block.isEmpty {
            buffer.append(block)
            while let end = buffer.firstIndex(of: 10) {
                try consume(buffer.prefix(upTo: end))
                buffer.removeSubrange(...end)
            }
            if buffer.count > 16_777_216 { throw CocoaError(.fileReadTooLarge) }
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0, !session.id.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        if !buffer.isEmpty { try consume(buffer) }
        return session
    }
}
