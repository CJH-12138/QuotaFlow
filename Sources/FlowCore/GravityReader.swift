import Foundation
import SQLite3

/// Summary rows supply lifecycle and workspace. Only completed generation metadata
/// is needed for token counts, never step_payload, conversations_fts or gen_metadata.
final class GravityReader {
    private let directories: [URL]
    private var cache: [URL: (Stamp, Session)] = [:]
    private var summaries: [URL: (Stamp, [Session])] = [:]

    init(gemini: URL) {
        directories = ["antigravity", "antigravity-cli"].map { gemini.appendingPathComponent($0) }
    }

    var watchPaths: [URL] {
        let files = Array(summaries.keys) + cache.sorted { $0.value.1.updated > $1.value.1.updated }.prefix(6).map(\.key)
        return directories + files.flatMap { [$0, URL(fileURLWithPath:$0.path + "-wal")] }
    }

    private struct Stamp: Equatable {
        let main: FileStamp
        let wal: FileStamp?
        init?(_ file: URL) {
            guard let main = FileStamp(file) else { return nil }
            self.main = main
            wal = FileStamp(URL(fileURLWithPath: file.path + "-wal"))
        }
    }

    func collect(_ snapshot: inout Snapshot) {
        var result: [String: Session] = [:]
        var retained = Set<URL>()
        func issue() { snapshot.issues[.antigravity] = "部分 Antigravity 记录无法读取" }
        for directory in directories {
            let db = directory.appendingPathComponent("conversation_summaries.db")
            guard let stamp = Stamp(db) else { summaries[db] = nil; continue }
            if summaries[db]?.0 != stamp {
                do { summaries[db] = (stamp, try readSummaries(db, stamp)) }
                catch { issue() }
            }
            for base in summaries[db]?.1 ?? [] {
                guard result[base.id].map({ $0.updated < base.updated }) ?? true else { continue }
                var session = base
                let name = base.id.dropFirst("agy:".count)
                let file = directory.appendingPathComponent("conversations/\(name).db")
                if let status = Stamp(file) {
                    retained.insert(file)
                    if cache[file]?.0 != status || cache[file]?.1.start != session.start {
                        do {
                            var detail = base
                            try readUsage(file, status, &detail)
                            cache[file] = (status, detail)
                        } catch { issue() }
                    }
                    if let detail = cache[file]?.1 {
                        session.model = detail.model
                        session.usage = detail.usage
                        session.recent = detail.recent
                        session.turn = detail.turn
                        session.days = detail.days
                        session.hours = detail.hours
                        session.models = detail.models
                        session.steps = detail.steps + session.steps
                        session.updated = max(session.updated, detail.updated)
                    }
                }
                result[base.id] = session
            }
        }
        cache = cache.filter { retained.contains($0.key) }
        snapshot.sessions += result.values.sorted { $0.id < $1.id }
    }

    private func readSummaries(_ db: URL, _ stamp: Stamp) throws -> [Session] {
        var rows = [Session]()
        let sql = """
            SELECT conversation_id, title, workspace_uris, status, killed, not_fully_idle,
              parent_conversation_id, step_count, unixepoch(last_modified_time, 'subsec'),
              unixepoch(last_user_input_time, 'subsec'), agent_name
            FROM conversation_summaries WHERE step_count > 0
            """
        try read(db, stamp, sql) { row in
            func string(_ n: Int32) -> String {
                sqlite3_column_text(row, n).map { String(cString: $0) } ?? ""
            }
            let id = string(0)
            let end = sqlite3_column_double(row, 8)
            guard UUID(uuidString: id) != nil, end > 0 else { return }
            var s = Session()
            s.source = .antigravity
            s.id = "agy:" + id
            s.project = "Antigravity"
            s.projectID = "Antigravity"
            if let dirs = try? JSONDecoder().decode([String].self, from: Data(string(2).utf8)),
               let folder = dirs.compactMap({ URL(string: $0) }).first(where: { $0.isFileURL }) {
                s.setDirectory(folder.path)
            }
            let parent = string(6)
            if UUID(uuidString: parent) != nil { s.parent = "agy:" + parent }
            let name = string(1).isEmpty && s.parent != nil ? string(10) : string(1)
            if !name.contains("\n") && name.count <= 80 { s.title = Privacy.clean(name, cap: 80) }
            let start = sqlite3_column_double(row, 9)
            if start > 0 && start <= end { s.start = Date(timeIntervalSince1970: start) }
            else { s.hasTurnTiming = false }
            let status = string(3).uppercased()
            let phase: Stage
            if sqlite3_column_int(row, 4) != 0 || status.hasSuffix("_CANCELLED") { phase = .stopped }
            else if status.hasSuffix("_ERROR") || status.hasSuffix("_FAILED") { phase = .failed }
            else if status.contains("WAITING_FOR_USER") || status.contains("PENDING_APPROVAL") { phase = .waiting }
            else if status.hasSuffix("_THINKING") { phase = .thinking }
            else if status.hasSuffix("_RUNNING") || sqlite3_column_int(row, 5) != 0 { phase = .working }
            else if status.hasSuffix("_IDLE") { phase = .idle }
            else { phase = .quiet }
            s.updated = Date(timeIntervalSince1970: end)
            s.phase = phase
            s.steps = [Step(id: -1, date: s.updated, title: "已记录 \(sqlite3_column_int64(row, 7)) 步",
                            bad: phase == .failed)]
            rows.append(s)
        }
        return rows
    }

    private func readUsage(_ url: URL, _ stamp: Stamp, _ s: inout Session) throws {
        let sql = "SELECT idx,metadata FROM steps WHERE step_type=15 ORDER BY idx"
        s.steps.removeAll()
        try read(url, stamp, sql) { row in
            let count = Int(sqlite3_column_bytes(row, 1))
            guard count > 0, count < 2_097_152, let raw = sqlite3_column_blob(row, 1) else { return }
            let meta = Message(UnsafeRawBufferPointer(start: raw, count: count))
            guard let token = meta.block(9), let model = token.uint(1), model == meta.uint(11),
                  let seconds = meta.block(1)?.uint(1), (1...4_102_444_800).contains(seconds) else { return }
            let rawInput = token.uint(2) ?? 0, output = token.uint(3) ?? 0, cached = token.uint(5) ?? 0
            guard max(rawInput, output, cached) <= 100_000_000, rawInput + output + cached > 0 else { return }
            var value = Usage()
            value.cached = cached
            value.input = rawInput + cached
            value.output = output
            value.total = value.input + value.output
            value.measure.count(input: value.input, cached: token.uint(5), written: nil,
                                output: token.uint(3), reasoning: nil, request: true)
            let date = Date(timeIntervalSince1970: Double(seconds) + Double(meta.block(1)?.uint(2) ?? 0) / 1e9)
            let name = Self.models[model] ?? "Antigravity · \(model)"
            value.api = APIAmount(value, model: name)
            let current = s.start.map { date >= $0 } ?? true
            s.record(value, at: date, model: name, current:current)
            s.model = name
            if !current { return }
            s.updated = max(s.updated, date)
            s.steps.append(Step(id: Int(sqlite3_column_int64(row, 0)), date: date,
                                title: "生成完成 · \(value.total.formatted()) tok"))
            if s.steps.count >= 120 { s.steps.removeFirst() }
        }
    }

    // Verified against model config IDs in this release's generation metadata.
    private static let models = [1535: "gemini-4-neon", 1534: "gemini-4-neon", 1533: "gemini-4-neon",
                                 1528: "gemini-4-hydrogen", 1525: "gemini-4-hydrogen",
                                 1530: "gemini-4-hydrogen-tiered-high", 1402: "claude-opus-5-5-high",
                                 1401: "claude-opus-5-5-medium", 1404: "claude-sonnet-5-5-medium"]

    private func read(_ url: URL, _ stamp: Stamp, _ sql: String, visit: (OpaquePointer) -> Void) throws {
        let live = (stamp.wal?.size ?? 0) > 0
        if live && FileStamp(URL(fileURLWithPath: url.path + "-shm")) == nil { throw CocoaError(.fileReadUnknown) }
        // immutable avoids opening/creating WAL files on closed databases. Live WALs require a normal read transaction.
        // macOS exposes /var through /private/var. Canonicalize the directory
        // while preserving SQLITE_OPEN_NOFOLLOW for the database itself.
        guard let dir = realpath(url.deletingLastPathComponent().path, nil) else { throw CocoaError(.fileReadUnknown) }
        defer { free(dir) }
        let path = URL(fileURLWithPath: String(cString: dir)).appendingPathComponent(url.lastPathComponent)
        let uri = path.absoluteString + (live ? "?mode=ro" : "?mode=ro&immutable=1")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK else { throw CocoaError(.fileReadNoPermission) }
        sqlite3_busy_timeout(db, 70)
        var cursor: OpaquePointer?
        defer { sqlite3_finalize(cursor) }
        guard sqlite3_prepare_v2(db, sql, -1, &cursor, nil) == SQLITE_OK, let cursor else { throw CocoaError(.fileReadCorruptFile) }
        var step = sqlite3_step(cursor)
        while step == SQLITE_ROW {
            autoreleasepool { visit(cursor) }
            step = sqlite3_step(cursor)
        }
        guard step == SQLITE_DONE else { throw CocoaError(.fileReadUnknown) }
    }
}

/// Bounded protobuf field lookup on SQLite-owned bytes. No payload strings are decoded.
private struct Message {
    let bytes: UnsafeRawBufferPointer
    init(_ bytes: UnsafeRawBufferPointer) { self.bytes = bytes }
    func uint(_ key: Int) -> Int? { field(key)?.0 }
    func block(_ key: Int) -> Message? { field(key)?.1 }
    private func field(_ key: Int) -> (Int?, Message?)? {
        var i = 0
        func varint() -> Int? {
            var value = 0
            for shift in stride(from: 0, through: 56, by: 7) {
                guard i < bytes.count else { return nil }
                let b = bytes[i]
                i += 1
                value |= Int(b & 127) << shift
                if b < 128 { return value }
            }
            return nil
        }
        while i < bytes.count {
            guard let tag = varint(), tag > 0 else { return nil }
            let wanted = tag >> 3 == key
            switch tag & 7 {
            case 0:
                guard let value = varint() else { return nil }
                if wanted { return (value, nil) }
            case 1: i += 8
            case 2:
                guard let length = varint(), length <= bytes.count - i else { return nil }
                if wanted { return (nil, Message(.init(rebasing: bytes[i..<(i + length)]))) }
                i += length
            case 5: i += 4
            default: return nil
            }
        }
        return nil
    }
}
