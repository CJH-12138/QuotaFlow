import SwiftUI
import FlowCore

enum TrendKind: String, CaseIterable { case tokens = "用量", cost = "等值费用", hits = "缓存率" }
enum RankKind: String, CaseIterable { case project = "项目", model = "模型", tool = "工具", session = "会话" }

struct StatisticsPane: View {
    @EnvironmentObject var flow: Flow
    enum Section: String, CaseIterable { case overview = "总览", usage = "用量分析", cache = "缓存分析", quota = "额度分析", tasks = "任务分析" }
    @State private var section = Section.overview
    @State private var selectedDay: Date?
    private var begin: Date { flow.rangeStart }
    private var end: Date { flow.rangeEnd }
    @State private var series = TrendKind.tokens
    @State private var rank = RankKind.project
    @State private var expanded = false
    var standalone = false
    private var calendar: Calendar { .current }

    var body: some View {
        let source = flow.usageScope
        let today = calendar.startOfDay(for: flow.now)
        let until = flow.days == -1 ? calendar.startOfDay(for: end) : today
        let from = rangeStart(source, today)
        let range = source.insights(from: from, to: until, now: flow.now)
        let data = selectedDay.map { source.insights(from: $0, to: $0, now: flow.now) } ?? range
        VStack(spacing: 12) {
            if standalone {
                HStack(spacing: 18) {
                    projectMenu
                    SourceBar(standalone:true)
                }
                Picker("分析范围", selection:$section) {
                    ForEach(Section.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().buttonStyle(.automatic)
                    .onChange(of:section) {
                        selectedDay = nil
                        series = section == .cache ? .hits : .tokens
                        rank = section == .tasks ? .session : .project
                    }
            }
            if section == .quota {
                QuotaPane()
            } else {
                report(source:source, today:today, from:from, until:until, data:data, range:range)
            }
        }.monospacedDigit()
        .onChange(of: flow.days) { selectedDay = nil }
        .onChange(of: flow.statsSessionID) { selectedDay = nil }
        .onChange(of: flow.board.project) { selectedDay = nil }
        .onChange(of: flow.source) { selectedDay = nil }
    }

    @ViewBuilder private func report(source: Snapshot, today: Date, from: Date, until: Date, data: Insight, range: Insight) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                controls(from: from, until: until)
                if let id = flow.statsSessionID, let s = source.sessions.first(where: { $0.id == id }) {
                    Button { flow.statsSessionID = nil } label: {
                        Label(flow.title(for: s) + "  ×", systemImage: "bubble.left").lineLimit(1)
                    }.foregroundStyle(Color.sea)
                }
                summary(data)
                if until > from && section != .tasks {
                    TrendGraph(data: range, from: from, to: until, series: $series, selection: $selectedDay,
                               standalone: standalone)
                }
                if !standalone || section == .usage {
                    TokenComposition(usage: data.usage, expanded: $expanded, standalone: standalone)
                }
            }.padding(15).tile()
            if section == .cache {
                let prior = calendar.date(byAdding:.day,value:-1,to:today) ?? today
                CacheOverview(data:data,yesterday:source.insights(from:prior,to:prior,now:flow.now).usage,
                              today:source.insights(from:today,to:today,now:flow.now).usage)
                TokenComposition(usage:data.usage,expanded:$expanded,standalone:true).padding(14).tile()
            }
            if section == .usage { HourlyUsage(data:data) }
            if section == .overview { PaceReport(scope:source) }
            if !flow.prefs.privacy {
                if section == .overview || section == .tasks {
                    WorkReport(data:data)
                }
                Rankings(data:data,rank:$rank,standalone:standalone)
                if section == .usage { ActivityYear(source:source,selection:$selectedDay) }
            }
    }

    private func rangeStart(_ source: Snapshot, _ today: Date) -> Date {
        switch flow.days {
        case -3: calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        case -2: calendar.dateInterval(of: .month, for: today)?.start ?? today
        case -1: calendar.startOfDay(for: begin)
        case 0: source.sessions.compactMap { $0.days.keys.min() }.min() ?? today
        default: calendar.date(byAdding: .day, value: 1 - flow.days, to: today) ?? today
        }
    }

    private var projectMenu: some View {
        Menu {
            Button("全部项目") { flow.chooseProject(nil) }
            ForEach(flow.projects) { p in
                Button(flow.projectLabel(p.id)) { flow.chooseProject(p.id) }
            }
        } label: { Label(flow.projectName, systemImage: "folder").lineLimit(1) }
            .frame(width: 185)
    }

    @ViewBuilder private func controls(from: Date, until: Date) -> some View {
        HStack(spacing: 5) {
            Text(flow.projectName).font(.headline).lineLimit(1).truncationMode(.middle)
            if flow.snapshot.indexing { Text("索引中").font(.caption) }
            Spacer(minLength: 0)
            ForEach([1, 7, 30], id: \.self) { days in
                Button(days == 1 ? "今天" : "\(days) 天") {
                    selectedDay = nil
                    flow.days = days
                }.chip(flow.days == days)
            }
            Menu {
                Button("本周") { flow.days = -3; selectedDay = nil }
                Button("本月") { flow.days = -2; selectedDay = nil }
                Button("近 90 天") { flow.days = 90; selectedDay = nil }
                Button("累计") { flow.days = 0; selectedDay = nil }
                Button("自定义") { flow.days = -1; selectedDay = nil }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            if !standalone {
                Button { flow.showStats() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").glassButton() }
                    .help("打开完整分析窗口")
            }
        }
        if flow.days == -1 {
            HStack {
                DatePicker("从", selection: $flow.rangeStart, in: ...end, displayedComponents: .date)
                DatePicker("到", selection: $flow.rangeEnd, in: begin...max(flow.now, end), displayedComponents: .date)
            }.controlSize(.small).onChange(of: begin) { selectedDay = nil }.onChange(of: end) { selectedDay = nil }
        }
        HStack {
            if let selectedDay {
                Button { self.selectedDay = nil } label: {
                    Text(selectedDay.formatted(.dateTime.year().month().day()) + "  ×  返回区间").foregroundStyle(Color.sea)
                }
            } else {
                Text((flow.days == 0 ? "累计 · " : "") + from.formatted(.dateTime.year().month().day()) +
                     (until > from ? " – " + until.formatted(.dateTime.year().month().day()) : ""))
            }
            Spacer()
            Text(flow.source?.rawValue ?? "全部工具")
        }.font(.caption).foregroundStyle(.secondary)
    }

    private func summary(_ data: Insight) -> some View {
        let u = data.usage
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Figure(title: "总 Token", text: data.hasUsage ? countText(u.total) : "—", color: .ink, large: true)
                    .help("\(u.total.formatted()) Token · 点击复制")
                    .onTapGesture { copyMetric(String(u.total)) }
                Divider().frame(height: 32)
                Figure(title: "缓存命中率", text: cacheText(u), color: .sea, large: true)
                    .help("有读数的缓存读取量 ÷ 对应总输入量，含缓存写入")
                if !flow.prefs.privacy {
                    Divider().frame(height: 32)
                    Figure(title: "API 等值 · 非账单", text: data.hasUsage ? u.api.formattedUSD : "—", color: .lavender, large: true)
                        .help("按各请求的本地模型单价估算。≥ 表示只覆盖部分用量")
                }
            }
            if data.partial || !data.hasUsage || flow.visibleSources.contains(where: { flow.snapshot.issues[$0] != nil }) {
                Text(!data.hasUsage ? "此范围暂无可计量记录" : data.partial ? "部分记录缺少读数，仅汇总有效样本" : "部分来源不可用，请查看数据源")
                    .font(.caption).foregroundStyle(Color.amber)
            }
        }
    }
}

extension View {
    func chip(_ on: Bool) -> some View {
        font(.system(size: 12, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .foregroundStyle(on ? Color.ink : .ink.opacity(0.74))
            .background(Color.ink.opacity(on ? 0.16 : 0.025), in: Capsule()).contentShape(Capsule())
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct Figure: View {
    let title: String, text: String
    var color: Color = .ink
    var large = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: large ? 12 : 11)).foregroundStyle(Color.ink.opacity(0.75))
            Text(text).font(.system(size: large ? 24 : 14, weight: .semibold, design: .rounded)).foregroundStyle(color)
        }.lineLimit(1).minimumScaleFactor(0.63).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}

struct TokenComposition: View {
    @EnvironmentObject var flow: Flow
    let usage: Usage
    @Binding var expanded: Bool
    let standalone: Bool
    private var measure: Measurements { usage.measure }
    private func number(_ value: Int, _ known: Bool) -> String {
        usage.total > 0 && known ? countText(value) : "—"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Divider()
            HStack {
                Text("Token 构成").font(.headline)
                Spacer()
                if !standalone {
                    Button(expanded ? "收起详情" : "缓存与计费") { expanded.toggle() }
                        .foregroundStyle(Color.sea).font(.caption)
                }
            }
            if usage.total > 0 && measure.inputKnown && measure.outputKnown && measure.readKnown {
                GeometryReader { g in
                    HStack(spacing: 0) {
                        ForEach(Array([usage.cached, max(0, usage.input - usage.cached - (measure.writeKnown ? usage.written : 0)), measure.writeKnown ? usage.written : 0, usage.output].enumerated()), id: \.offset) { i, value in
                            [Color.sea, .blue, .amber, .lavender][i]
                                .frame(width: g.size.width * Double(value) / Double(max(1, usage.input + usage.output)))
                        }
                    }.clipShape(Capsule())
                }.frame(height: 7)
            }
            HStack {
                Figure(title: "缓存读取", text: number(usage.cached, measure.readKnown), color: .sea)
                Figure(title: measure.writeKnown ? "普通输入" : "未命中输入", text: measure.writeKnown ? unitCount(usage.ordinary) : number(usage.input - usage.cached, measure.readKnown), color: Color.sky)
                Figure(title: "缓存写入", text: number(usage.written, measure.writeKnown), color: .amber)
                Figure(title: "输出", text: number(usage.output, measure.outputKnown), color: .lavender)
            }
            if expanded || standalone {
                HStack {
                    Figure(title: "输入合计", text: number(usage.input, measure.inputKnown))
                    Figure(title: "有效输入", text: measure.coveredInput > 0 ? countText(measure.coveredInput) : "—")
                    Figure(title: "其中推理", text: number(measure.reasoning, measure.reasoningKnown))
                    Figure(title: "请求命中率", text: pct(usage.requestHitRatio))
                }
                HStack {
                    Figure(title: "有效请求", text: number(measure.requests, measure.requestsKnown))
                    Figure(title: "平均每次", text: unitCount(usage.averageRequest.map { Int($0) }))
                    Figure(title: "缓存样本", text: measure.measuredReads > 0 ? "\(measure.hits)/\(measure.measuredReads)" : "—")
                    Figure(title: "价格覆盖率", text: pct(usage.priceCoverage))
                }
                if measure.coveredInput > 0 {
                    Text("缓存读取 \(usage.cached.formatted()) ÷ 有效输入 \(measure.coveredInput.formatted()) = " + pct(usage.cacheRatio, digits: 2))
                        .font(.caption).foregroundStyle(Color.sea).textSelection(.enabled)
                }
                Text("读取和写入计入输入，推理计入输出。请求命中按至少读取一次缓存计算。")
                    .font(.caption).foregroundStyle(.secondary)
                if !flow.prefs.privacy && usage.api.priced > 0 {
                    costs
                }
            }
        }
    }

    private var costs: some View {
        let a = usage.api
        return VStack(spacing: 9) {
            Divider()
            HStack {
                Text(a.unknown > 0 ? "费用明细 · 已定价部分" : "费用明细 · API 等值").font(.headline)
                Spacer()
                Text((a.cacheSavings < 0 ? "缓存增加 " : "缓存节省 ") + "≈" + usd(abs(a.cacheSavings)))
                    .foregroundStyle(Color.sea).help("对照所有输入按普通输入单价计费，已考虑写入成本，不等于订阅节省")
            }
            HStack {
                Figure(title: "普通输入", text: usd(a.inputCost))
                Figure(title: "缓存读取", text: usd(a.readCost))
                Figure(title: "缓存写入", text: usd(a.writeCost))
                Figure(title: "输出", text: usd(a.outputCost))
            }
        }
    }
}

struct StatsWindow: View {
    @EnvironmentObject var flow: Flow
    var body: some View {
        ScrollView {
            StatisticsPane(standalone: true).buttonStyle(.plain).padding(20)
        }.background { GlassBackdrop(shape:Rectangle()) }
            .foregroundStyle(Color.ink).preferredColorScheme(flow.appearance.scheme)
            .frame(minWidth: 760, idealWidth: 888, minHeight: 530, idealHeight: 750)
    }
}
