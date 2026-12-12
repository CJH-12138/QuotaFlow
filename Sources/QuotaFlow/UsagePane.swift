import SwiftUI
import FlowCore

func usd(_ value: Double) -> String {
    if value > 0 && value < 0.01 { return "<$0.01" }
    return value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
}

extension APIAmount {
    var formattedUSD: String {
        if priced == 0 && unknown > 0 { return "未定价" }
        return (unknown > 0 ? "≥" : "≈") + usd(dollars)
    }
}

private struct EquivalentRow: View {
    @EnvironmentObject var flow: Flow
    let estimate: Equivalent

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("周期 API 等值估算 · 非余额").font(.system(size: 12, weight: .semibold))
                Spacer()
                if flow.board.project != nil, flow.showProjects, estimate.project.priced > 0 {
                    Text(flow.projectName).lineLimit(1).truncationMode(.middle)
                    Text(estimate.project.formattedUSD).foregroundStyle(Color.sea)
                }
            }.font(.caption)
            HStack(spacing: 4) {
                figure("已用", estimate.used.priced == 0 && estimate.used.unknown == 0 ? "—" : estimate.used.formattedUSD, .ink)
                Divider().frame(height: 25)
                figure("预计剩余", estimate.remaining.map { "≈" + usd($0) } ?? "—", .sea)
                Divider().frame(height: 25)
                figure("预计总额", estimate.total.map { "≈" + usd($0) } ?? "—", .lavender)
            }
            if estimate.total == nil {
                Text(flow.snapshot.indexing ? "正在汇总本机记录" : (estimate.used.unknown > 0 ? "部分用量缺少单价" : "本周期数据不足"))
                    .font(.caption2).opacity(0.72)
            }
        }
        .padding(10).background(Color.ink.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
        .help("按本周期模型用量折算美元，再按已用百分比推算总额。实际费用以账单为准。")
    }

    func figure(_ label: String, _ amount: String, _ color: Color) -> some View {
        VStack(spacing: 3) {
            Text(label).font(.caption).opacity(0.8)
            Text(amount).font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.72).foregroundStyle(color)
        }.frame(maxWidth: .infinity)
    }
}

struct QuotaPane: View {
    @EnvironmentObject var flow: Flow
    var body: some View {
        ForEach(flow.visibleSources) { tool in
            ToolQuota(tool: tool)
        }
    }
}

private struct ToolQuota: View {
    @EnvironmentObject var flow: Flow
    let tool: AgentSource
    @State private var selectedMinutes: Int?

    var body: some View {
        let quota = flow.snapshot.quotas[tool]
        let limits = quota?.limits ?? []
        let selected = limits.first(where: { $0.minutes == selectedMinutes }) ?? limits.first
        let today = flow.dayUsage(tool)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                ClientIcon(source: tool, size: 19)
                Text(tool.rawValue).font(.headline).foregroundStyle(tool.accent)
                if let plan = quota?.plan, !flow.prefs.privacy { Text(plan.capitalized).opacity(0.76) }
                Spacer()
                if let quota {
                    Text("账户快照 · " + quota.date.formatted(.dateTime.month().day().hour().minute()))
                        .font(.caption).opacity(0.78)
                } else { Text("暂无额度快照").font(.caption).opacity(0.78) }
            }
            if !limits.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(limits.enumerated()), id: \.offset) { i, limit in
                        window(limit, index: i, on: limit == selected)
                    }
                }
            }
            if let selected {
                ForecastRow(window: selected, tool: tool)
                if tool == .codex && !flow.prefs.privacy,
                   let estimate = flow.snapshot.equivalent(for: selected, at: flow.now, projectID: flow.board.project) {
                    EquivalentRow(estimate: estimate)
                    CycleHistory(window:selected)
                }
            }
            if let credits = quota?.credits, !flow.prefs.privacy {
                LabeledContent("积分余额", value: credits).font(.caption)
            }
            if let issue = flow.snapshot.issues[tool], flow.source == nil {
                Text(issue).font(.caption).foregroundStyle(Color.amber)
            }
            Divider()
            Button {
                flow.chooseSource(tool)
                flow.statsSessionID = nil
                flow.page = .stats
                flow.days = 1
            } label: {
                HStack(spacing: 6) {
                    Text(flow.projectName + " · 今日").lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(today.total > 0 ? countText(today.total) + " tok" : "暂无用量").bold()
                    if !flow.prefs.privacy && today.total > 0 { Text(today.api.formattedUSD).foregroundStyle(tool.accent) }
                    Image(systemName: "chevron.right").font(.caption)
                }.contentShape(Rectangle())
            }
        }.monospacedDigit().padding(14).tile()
    }

    private func window(_ w: Limit, index: Int, on: Bool) -> some View {
        let valid = w.valid(flow.now)
        let color: Color = w.remaining <= 10 ? .amber : (index == 0 ? .sea : .lavender)
        return Button { selectedMinutes = w.minutes } label: {
            HStack(spacing: 9) {
                ProgressRing(window: w, index: index, date: flow.now, size: 45)
                    .overlay { Text(valid ? "\(w.remaining)%" : "—").font(.system(size: 12, weight: .bold)) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(w.label + (valid ? " 剩余" : " 待更新")).fontWeight(.semibold)
                    if valid, let reset = w.resets {
                        Text(intervalText(reset.timeIntervalSince(flow.now)) + "后重置").font(.caption).foregroundStyle(color)
                        Text(reset.formatted(.dateTime.month().day().hour().minute())).font(.caption2).opacity(0.78)
                    } else {
                        Text(valid ? "未提供重置时间" : "等待新快照").font(.caption).opacity(0.78)
                    }
                }.lineLimit(1).minimumScaleFactor(0.75)
            }.padding(9).frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
                .background(color.opacity(on ? 0.10 : 0.025), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(on ? color.opacity(0.6) : .ink.opacity(0.13)))
                .contentShape(Rectangle())
        }.accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct ForecastRow: View {
    @EnvironmentObject var flow: Flow
    let window: Limit
    let tool: AgentSource
    var body: some View {
        let value = flow.snapshot.forecast(window, source: tool, now: flow.now)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(window.label + " · 消耗").fontWeight(.medium)
                Spacer()
                Text("近 30 分 " + change(value.halfHour))
                Text("近 1 时 " + change(value.hour))
            }
            if let date = flow.snapshot.quotas[tool]?.date {
                let age = flow.now.timeIntervalSince(date)
                let freshness = age < 0 ? "请检查系统时间" : (age < 60 ? "刚刚更新" : intervalText(age) + "前更新")
                Text(freshness + (age > 600 ? " · 快照已过 10 分钟" : " · 同周期 " + String(value.sampleCount) + " 个样本"))
                    .foregroundStyle(age > 600 ? Color.amber : Color.ink.opacity(0.72))
            }
            if let rate = value.hourlyRate, let budget = value.budget {
                Text(String(format:"当前 %.2f  ·  可用预算 %.2f 个百分点 / 小时",rate,budget))
            }
            if let end = value.exhaustion, let left = value.atReset {
                if let reset = window.resets, end < reset {
                    Text("预计 " + end.formatted(.dateTime.month().day().hour().minute()) + " 耗尽 · 比重置早 " + intervalText(reset.timeIntervalSince(end)))
                        .foregroundStyle(Color.amber)
                }
                HStack {
                    Text(left > 0 ? "按当前速度，重置前约剩 " + pct(left / 100) :
                        "约 " + intervalText(end.timeIntervalSince(flow.now)) + "后耗尽")
                    Spacer()
                    Text(left > 0 ? "预计够用" : "有耗尽风险").foregroundStyle(left > 0 ? Color.sea : .amber)
                }
            } else {
                Text("样本不足、波动较大或缺少重置时间时暂停预测").opacity(0.68)
            }
        }.font(.caption).lineLimit(1).minimumScaleFactor(0.82)
    }

    func change(_ n: Double?) -> String {
        n.map { $0.formatted(.number.precision(.fractionLength(0...1))) + " 个百分点" } ?? "—"
    }
}

private struct CycleHistory: View {
    @EnvironmentObject var flow: Flow
    let window: Limit
    @State private var open = false
    var body: some View {
        DisclosureGroup("历史周期 · 账户 API 等值", isExpanded:$open) {
            if open {
                let rows = flow.snapshot.priorCycles(window)
                if rows.isEmpty { Text("暂无可比较的历史周期").foregroundStyle(.secondary) }
                ForEach(rows,id:\.0) { date, value in
                    HStack {
                        Text(date.formatted(.dateTime.month().day().hour().minute()))
                        Spacer()
                        Text("已用 " + value.used.formattedUSD)
                        Text("预计总额 " + (value.total.map { "≈" + usd($0) } ?? "样本不足"))
                    }.lineLimit(1).minimumScaleFactor(0.75)
                }
            }
        }.font(.caption)
    }
}
