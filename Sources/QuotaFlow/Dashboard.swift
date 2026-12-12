import AppKit
import SwiftUI
import FlowCore

enum CapsuleMode: String, CaseIterable, Codable {
    case quota = "额度", usage = "消耗", cache = "缓存", speed = "速度", risk = "风险", custom = "自定义"
}
enum CapsuleMetric: String, CaseIterable, Codable {
    case quota = "短周期", week = "周额度", tokens = "今日用量", cost = "今日等值", cache = "缓存率"
    case reads = "缓存读取", speed = "请求速度", turn = "本轮用量", runway = "预计耗尽"
}
enum DesktopSize: String, CaseIterable, Codable { case off = "关闭", small = "小号", medium = "中号" }
struct DashboardSettings: Equatable, Codable {
    var mode = CapsuleMode.quota
    var custom: [CapsuleMetric] = [.tokens, .cache]
    var next = true
    var desktop = DesktopSize.off
    static let key = "dashboard-v1"
    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return settings
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

func pct(_ value: Double?, digits: Int = 1) -> String {
    guard let value, value.isFinite else { return "—" }
    return value.formatted(.percent.precision(.fractionLength(0...digits)))
}

func unitCount(_ value: Int?) -> String { value.map(countText) ?? "—" }

func intervalText(_ seconds: Double) -> String {
    let m = max(0, Int(seconds / 60))
    if m >= 1440 { return "\(m/1440)天\(m%1440/60)时" }
    if m >= 60 { return "\(m/60)时\(m%60)分" }
    return m == 0 ? "不足1分" : "\(m)分"
}

extension Flow {
    var usageScope: Snapshot { snapshot.scoped(source).filtered(project: board.project, sessionID: statsSessionID) }
    func dayUsage(_ tool: AgentSource) -> Usage {
        snapshot.scoped(tool).filtered(project: board.project).aggregate(1, ending: now).usage
    }
    func inspect(_ session: Session) {
        statsSessionID = session.id
        days = 0
        page = .stats
    }
    func appURL(_ tool: AgentSource) -> URL? {
        let ids: [AgentSource: String] = [.codex: "com.openai.codex", .claude: "com.anthropic.claudefordesktop",
                                          .antigravity: "com.google.antigravity", .dsh: "com.deepseek.dsh"]
        return ids[tool].flatMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:))
    }
    func threadLink(_ s: Session) -> URL? {
        guard !prefs.privacy, s.source == .codex, UUID(uuidString: s.id) != nil, appURL(.codex) != nil else { return nil }
        return URL(string: "codex://threads/" + s.id)
    }
    func visit(_ s: Session) {
        let workspace = NSWorkspace.shared
        guard let client = appURL(s.source) else {
            if !prefs.privacy, s.projectID.hasPrefix("/"), FileManager.default.fileExists(atPath: s.projectID) {
                workspace.activateFileViewerSelecting([URL(fileURLWithPath: s.projectID)])
            } else { notify("找不到对应客户端") }
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        let completion: @Sendable (NSRunningApplication?, Error?) -> Void = { [weak self] _, error in
            if error != nil { Task { @MainActor in self?.notify("未能打开客户端") } }
        }
        if let url = threadLink(s) {
            workspace.open([url], withApplicationAt: client, configuration: config, completionHandler: completion)
        } else { workspace.openApplication(at: client, configuration: config, completionHandler: completion) }
    }
    func visitLabel(_ s: Session) -> String {
        if threadLink(s) != nil { return "前往对话" }
        return appURL(s.source) != nil ? "打开客户端" : "定位项目"
    }
    func togglePriority(_ id: String) {
        if priorities.contains(id) { priorities.remove(id) } else { priorities.insert(id) }
    }
}

struct CustomCapsule: View {
    @EnvironmentObject var flow: Flow
    let tool: AgentSource

    private var metrics: [CapsuleMetric] {
        switch flow.dashboard.mode {
        case .quota: [.quota,.week,.cache]
        case .usage: [.tokens,.cost]
        case .speed: [.speed,.turn]
        case .cache: [.cache,.reads]
        case .risk: [.quota,.runway]
        case .custom: flow.dashboard.custom
        }
    }

    var body: some View {
        let today = flow.dayUsage(tool)
        let list = visibleMetrics

        let short = flow.badgeWidth < 230 || list.count > 2
        HStack(spacing: short ? 4 : 8) {
            ClientIcon(source:tool, size:16)
            ForEach(Array(list.enumerated()), id: \.offset) { index, metric in
                if index > 0 { Divider().frame(height:12) }
                let value = text(metric, today:today, short:short)
                Text(value).help(metric.rawValue + " · " + value)
                    .foregroundStyle(index == 0 ? Color.sea : .ink)
                    .accessibilityLabel(metric.rawValue + value)
            }
            if flow.dashboard.mode == .quota, flow.badgeWidth >= 295, !flow.prefs.privacy,
               let q = flow.snapshot.quotas[tool], q.limits.count == 1, let credits = q.credits {
                Divider().frame(height:12)
                Text("积分 " + credits).foregroundStyle(Color.lavender)
            }
        }.font(.system(size:short ? 11 : 12, weight:.semibold)).monospacedDigit()
            .padding(.horizontal,8).lineLimit(1).minimumScaleFactor(0.74)
    }

    private var visibleMetrics: [CapsuleMetric] {
        guard flow.dashboard.mode == .quota else { return metrics.filter { !flow.prefs.privacy || $0 != .cost } }
        let windows = flow.snapshot.quotas[tool]?.limits ?? []
        if windows.isEmpty { return [.tokens,.cache] }
        return windows.count > 1 && flow.badgeWidth >= 248 ? [.quota,.week,.cache] : [.quota,.cache]
    }

    private func text(_ metric: CapsuleMetric, today: Usage, short: Bool) -> String {
        let limits = flow.snapshot.quotas[tool]?.limits ?? []
        switch metric {
        case .quota, .week:
            let window = metric == .week ? limits.first { $0.minutes == 10080 } : (limits.first { $0.minutes != 10080 } ?? limits.first)
            guard let window else { return "余量 —" }
            return window.compactLabel + (window.valid(flow.now) ? " \(window.remaining)%" : " 待更新")
        case .tokens: return "今日 " + (today.total > 0 ? countText(today.total) : "—")
        case .cost: return today.total > 0 ? today.api.formattedUSD : "等值 —"
        case .cache: return "今日命中 " + cacheText(today)
        case .reads: return (short ? "读 " : "已读取 ") + (today.total > 0 && today.measure.readKnown ? countText(today.cached) : "—")
        case .turn: return (flow.focus.map { $0.usage.total > 0 ? countText($0.usage.total) : "—" } ?? "—") + " tok"
        case .speed: return (flow.focus?.requestRate.map { String(format: "%.0f", $0) } ?? "—") + " tok/s"
        case .runway:
            guard let w = limits.first else { return "暂无预测" }
            let forecast = flow.snapshot.forecast(w, source:tool, now:flow.now)
            guard let date = forecast.exhaustion else { return "暂无预测" }
            return forecast.risk == false ? "预计够用" : intervalText(date.timeIntervalSince(flow.now)) + "耗尽"
        }
    }
}
