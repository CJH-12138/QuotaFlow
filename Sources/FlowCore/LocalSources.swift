import Foundation

/// One snapshot for navigation. Each reader owns its file offsets, identity space and quota.
package final class LocalSources {
    private let codex: Monitor
    private let claude: ClaudeReader
    private let dsh: DSHReader
    private let gravity: GravityReader
    private var nextScan = Date.distantPast
    private var others = Snapshot()

    package init(codexRoot: URL = Monitor.defaultRoot, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                 claudeRoot: URL? = nil) {
        codex = Monitor(root: codexRoot)
        claude = ClaudeReader(root: claudeRoot ?? home.appendingPathComponent(".claude"),
                              desktop: home.appendingPathComponent("Library/Application Support/Claude"))
        dsh = DSHReader(home: home)
        gravity = GravityReader(gemini: home.appendingPathComponent(".gemini"))
    }

    package var watchPaths: [URL] {
        codex.watchPaths + claude.watchPaths + gravity.watchPaths + dsh.watchPaths
    }

    package func poll(showOutput: Bool = false, force: Bool = false, changed: Set<URL> = [], partial: ((Snapshot) -> Void)? = nil) -> Snapshot {
        let fileWake = !changed.isEmpty
        let discovery = changed.contains { $0.hasDirectoryPath || $0.pathExtension.isEmpty }
        // Let Codex writes through immediately. Periodic discovery runs on the timer,
        // independently of the frequency of command output.
        let codexWrite = fileWake && !discovery && changed.isSubset(of: codex.watchPaths)
        if force || (!codexWrite && (fileWake || Date() >= nextScan)) {
            var extra = Snapshot()
            claude.collect(&extra)
            gravity.collect(&extra)
            dsh.collect(&extra)
            others = extra
            nextScan = Date().addingTimeInterval(2)
        }
        func merged(_ base: Snapshot) -> Snapshot {
            var snapshot = base
            snapshot.sessions += others.sessions
            snapshot.quotas.merge(others.quotas) { _, value in value }
            snapshot.issues.merge(others.issues) { _, value in value }
            return snapshot
        }
        let base = codex.poll(showOutput: showOutput, force: force || discovery, written: codexWrite ? changed : [], partial: { partial?(merged($0)) })
        return merged(base)
    }
}

struct FileStamp: Equatable {
    let modified: Date
    let size: Int
    let id: UInt64

    init?(_ url: URL) {
        guard let data = try? FileManager.default.attributesOfItem(atPath: url.path),
              data[.type] as? FileAttributeType == .typeRegular,
              let date = data[.modificationDate] as? Date, let length = data[.size] as? Int,
              let inode = data[.systemFileNumber] as? UInt64 else { return nil }
        modified = date
        size = length
        id = inode
    }
}

extension Session {
    mutating func setDirectory(_ path: String?) {
        guard let path, path.hasPrefix("/") else { return }
        let root = URL(fileURLWithPath: path).standardizedFileURL
        project = root.lastPathComponent
        projectID = root.path
    }
    mutating func log(_ title: String, _ date: Date, _ stage: Stage) {
        let id = (steps.last?.id ?? 0) + 1
        updated = date
        phase = stage
        steps.append(Step(id: id, date: date, title: title, bad: stage == .failed))
        if steps.count > 120 { steps.removeFirst() }
    }
}
