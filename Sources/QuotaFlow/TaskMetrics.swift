import SwiftUI
import FlowCore

struct TurnReport: View {
    @EnvironmentObject var flow: Flow
    let s: Session
    @State private var expanded = false

    var body: some View {
        let u = s.usage
        let t = s.turn
        let timing = t.times(at: s.stage(flow.now).live ? flow.now : s.updated)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(s.phase == .done ? "任务结算" : s.hasTurnTiming ? "本轮用量" : "会话累计", systemImage: "chart.bar.xaxis")
                    .font(.headline)
                Spacer()
                if !flow.prefs.privacy {
                    Button { flow.togglePriority(s.id) } label: {
                        Image(systemName: flow.priorities.contains(s.id) ? "star.fill" : "star")
                            .foregroundStyle(flow.priorities.contains(s.id) ? Color.amber : .ink)
                    }.help("优先接续此会话")
                    Button("用量详情") { flow.inspect(s) }.foregroundStyle(Color.sea)
                    Button { flow.visit(s) } label: {
                        Label(flow.visitLabel(s), systemImage: "arrow.up.forward.circle")
                    }.foregroundStyle(Color.sea)
                }
            }
            if t.plannedSteps > 0 {
                HStack {
                    ProgressView(value: Double(t.completedSteps), total: Double(t.plannedSteps)).tint(s.stage(flow.now).color)
                    Text("\(t.completedSteps) / \(t.plannedSteps) 步")
                }
                if !t.activeStep.isEmpty && !flow.prefs.privacy && s.phase.live { Text(t.activeStep).lineLimit(2) }
            }
            if flow.prefs.showTokens {
                HStack {
                    Figure(title:s.hasTurnTiming ? "本轮 Token" : "已记录", text:u.total > 0 ? countText(u.total) : "—")
                    Figure(title:"会话累计", text:s.days.isEmpty ? "—" : countText(s.lifetime.total))
                    Figure(title:"本轮命中率", text:cacheText(u), color:.sea)
                    if !flow.prefs.privacy { Figure(title:"API 等值", text:u.total > 0 ? u.api.formattedUSD : "—", color:.lavender) }
                }
            }
            if flow.prefs.showTokens {
                RequestCache(session: s)
                ContextMeter(turn:t)
            }
            if flow.prefs.showSpeed || flow.prefs.showElapsed {
                HStack {
                    if flow.prefs.showSpeed {
                        Figure(title:s.phase == .done ? "请求均速" : "最近请求", text:rate(s.requestRate))
                        Figure(title:"整轮效率", text:rate(s.outputRate(flow.now)))
                    }
                    Figure(title:"工具调用", text:s.hasTurnTiming && s.source != .antigravity ? "\(timing.tools) 次" : "—")
                    Figure(title:"上下文压缩", text:s.source == .codex ? "\(timing.compactions) 次" : "—")
                }
            }
            if flow.prefs.showElapsed && s.hasTurnTiming && s.source != .antigravity {
                HStack {
                    Text("执行工具  " + duration(Int(timing.toolSeconds)))
                    Spacer()
                    Text("等待确认  " + duration(Int(timing.waitSeconds)))
                }.foregroundStyle(.secondary)
            }
            if let limits = flow.snapshot.quotas[s.source]?.limits, !limits.isEmpty {
                HStack {
                    Text("账户余量")
                    Spacer()
                    ForEach(Array(limits.enumerated()), id: \.offset) { _, limit in
                        Text(limit.label + " " + (limit.valid(flow.now) ? "\(limit.remaining)%" : "待更新"))
                            .foregroundStyle(Color.sea)
                    }
                }
            }
            if flow.prefs.showTokens && u.total > 0 && !flow.prefs.privacy {
                TokenComposition(usage:u, expanded:$expanded, standalone:false)
            }
        }.font(.caption).monospacedDigit().padding(13).tile()
    }
    private func rate(_ r: Double?) -> String {
        r.map { String(format:"%.1f", $0) + " tok/s" } ?? "—"
    }
}

struct ParallelIndicator: View {
    @EnvironmentObject var flow: Flow

    var body: some View {
        let others = flow.parallel.filter { $0.id != flow.board.selected }
        let commands = flow.focus?.backgroundCount ?? 0
        if !others.isEmpty || commands > 0 {
            HStack(spacing: 4) {
                if commands > 0 {
                    HStack(spacing: 2) { Image(systemName: "terminal"); Text(String(commands)) }
                        .help("当前会话有 \(commands) 条后台命令")
                }
                if !others.isEmpty {
                    HStack(spacing: 2) { Image(systemName: "square.stack"); Text(String(others.count)) }
                        .help("其他进行中的会话\n" + others.map { $0.source.short + " · " + $0.stage(flow.now).rawValue }.joined(separator: "\n"))
                }
            }
            .font(.system(size: 10, weight: .medium)).monospacedDigit()
            .foregroundStyle(Color.ink.opacity(0.76)).fixedSize()
        }
    }
}
