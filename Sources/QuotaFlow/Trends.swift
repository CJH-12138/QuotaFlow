import SwiftUI
import FlowCore

struct TrendGraph: View {
    @EnvironmentObject var flow: Flow
    let data: Insight
    let from: Date, to: Date
    @Binding var series: TrendKind
    @Binding var selection: Date?
    let standalone: Bool
    private var kind: TrendKind { flow.prefs.privacy && series == .cost ? .tokens : series }

    private func amount(_ day: Date) -> Double? {
        guard let item = data.days[day] else { return nil }
        switch kind {
        case .tokens: return Double(item.total)
        case .cost: return item.api.priced > 0 ? item.api.dollars : nil
        case .hits: return item.cacheRatio
        }
    }
    private func label(_ date: Date) -> String {
        guard let value = amount(date) else { return "无记录" }
        switch kind {
        case .tokens: return Int(value).formatted() + " tok"
        case .cost: return data.days[date]?.api.formattedUSD ?? "—"
        case .hits: return pct(value, digits: 2)
        }
    }
    var body: some View {
        let height: CGFloat = standalone ? 100 : 58
        let calendar = Calendar.current
        let count = max(1, (calendar.dateComponents([.day], from: from, to: to).day ?? 0) + 1)
        let peak = kind == .hits ? 1.0 : max(0.000001, data.days.keys.compactMap(amount).max() ?? 0)
        let color: Color = kind == .tokens ? .sea : (kind == .hits ? .blue : .lavender)
        VStack(spacing: 6) {
            HStack {
                Text("每日趋势").font(.headline)
                Spacer()
                ForEach(TrendKind.allCases.filter { !flow.prefs.privacy || $0 != .cost }, id: \.self) { tab in
                    Button(tab.rawValue) { series = tab }.chip(tab == kind)
                }
            }
            GeometryReader { proxy in
                let width = max(12, proxy.size.width / CGFloat(count))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .bottom, spacing: 0) {
                        ForEach(0..<count, id: \.self) { i in
                            let date = calendar.date(byAdding: .day, value: i, to: from) ?? from
                            let value = amount(date)
                            let ratio = (value ?? 0) / peak
                            Button { selection = selection == date ? nil : date } label: {
                                VStack(spacing: 3) {
                                    Spacer(minLength: 0)
                                    if let value {
                                        RoundedRectangle(cornerRadius: min(5, width / 4))
                                            .fill(color.gradient)
                                            .frame(width: min(width * 0.74, 54), height: value == 0 ? 1 : max(2, height * ratio))
                                    } else {
                                        Circle().fill(Color.ink.opacity(0.25)).frame(width: 3, height: 3)
                                    }
                                    Text(count < 9 || (width >= 27 && i % 5 == 0) ? date.formatted(.dateTime.day()) : " ")
                                        .font(.system(size: 10)).foregroundStyle(.secondary).frame(height: 12)
                                }.frame(width: width, height: height + 16).contentShape(Rectangle())
                                    .opacity(selection == nil || selection == date ? 1 : 0.37)
                            }.help(date.formatted(.dateTime.month().day()) + " · " + label(date))
                                .accessibilityLabel(date.formatted(date:.abbreviated,time:.omitted) + label(date))
                        }
                    }
                }.defaultScrollAnchor(.trailing)
            }.frame(height: height + 16)
            HStack {
                Text(from.formatted(.dateTime.month().day()))
                Spacer()
                Text("灰点表示无记录").opacity(0.8)
                Spacer()
                Text(to.formatted(.dateTime.month().day()))
            }.font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct Rankings: View {
    @EnvironmentObject var flow: Flow
    let data: Insight
    @Binding var rank: RankKind
    let standalone: Bool
    @State private var byCost = false
    private struct Row: Identifiable {
        var id: String, name: String, value: Usage
        var source: AgentSource?
    }
    private var rows: [Row] {
        var items = [Row]()
        switch rank {
        case .project:
            items = data.projects.map { Row(id: $0.key, name: flow.projectLabel($0.key), value: $0.value) }
        case .model:
            items = data.models.map { Row(id: $0.key, name: $0.key, value: $0.value) }
        case .tool:
            items = data.tools.map { Row(id: $0.key.rawValue, name: $0.key.rawValue, value: $0.value, source: $0.key) }
        case .session:
            items = flow.snapshot.sessions.compactMap { s in
                guard let value = data.sessions[s.id] else { return nil }
                return Row(id:s.id, name:flow.title(for:s), value:value, source:s.source)
            }
        }
        return items.sorted {
            let left = byCost ? $0.value.api.dollars : Double($0.value.total)
            let right = byCost ? $1.value.api.dollars : Double($1.value.total)
            return left == right ? $0.id < $1.id : left > right
        }
    }
    var body: some View {
        let list = rows
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 4) {
                ForEach(RankKind.allCases, id: \.self) { tab in
                    Button(tab.rawValue) { rank = tab }.chip(tab == rank)
                }
                Spacer()
                Button { byCost.toggle() } label: {
                    Label(byCost ? "按费用" : "按用量", systemImage: "arrow.up.arrow.down")
                        .font(.caption).foregroundStyle(Color.sea)
                }.help("切换排行方式")
            }
            if list.isEmpty { Text("这段时间没有可计量的记录").font(.caption).foregroundStyle(.secondary) }
            if standalone && list.count > 6 {
                ScrollView { LazyVStack(spacing: 11) { ForEach(list) { row($0) } } }.frame(height: 162)
            } else {
                ForEach(list.prefix(standalone ? 6 : 4)) { row($0) }
            }
        }.padding(14).tile()
    }

    private func row(_ item: Row) -> some View {
        let value = item.value
        let fraction = byCost ? (data.usage.api.dollars > 0 && value.api.priced > 0 ? value.api.dollars / data.usage.api.dollars : nil) :
            Double(value.total) / Double(max(1, data.usage.total))
        return HStack(spacing: 7) {
            HStack(spacing: 4) {
                if let tool = item.source { ClientIcon(source: tool) }
                Text(item.name).lineLimit(1).truncationMode(.middle)
            }.frame(width: standalone ? 107 : 85, alignment: .leading)
            GeometryReader { proxy in
                Capsule().fill(Color.ink.opacity(0.1))
                    .overlay(alignment: .leading) {
                        Capsule().fill((item.source?.accent ?? Color.sea).gradient)
                            .frame(width: proxy.size.width * (fraction ?? 0))
                    }
            }.frame(height: 5)
            if standalone || flow.expandedWidth >= 520 {
                Text("命中 " + cacheText(value)).foregroundStyle(Color.sea).frame(width:78,alignment:.trailing)
            }
            if standalone || flow.expandedWidth >= 520 {
                Text(pct(fraction)).frame(width:44,alignment:.trailing)
            } else {
                Text("命中 " + cacheText(value)).foregroundStyle(Color.sea).frame(width:73,alignment:.trailing)
            }
            Text(countText(value.total)).frame(width: 57, alignment: .trailing)
            Text(value.api.formattedUSD).foregroundStyle(Color.sea).frame(width: 78, alignment: .trailing)
        }.font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.72)
            .help(item.name + " · " + value.total.formatted() + " tok · 缓存 " + pct(value.cacheRatio, digits: 2))
    }
}

struct WorkReport: View {
    let data: Insight
    private var work: Work { data.work }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("任务效率").font(.headline)
            HStack {
                Figure(title:"当前运行", text:"\(data.live)", color:.sea)
                Figure(title:"待确认", text:"\(data.waiting)", color:.amber)
                Figure(title:"已完成", text:work.turns > 0 ? "\(work.completed)" : "—")
            }
            Divider()
            line("中断 / 失败", work.turns > 0 ? "\(work.stopped) / \(work.failed)" : "—")
            line("平均任务耗时", work.mean.map { duration(Int($0)) } ?? "—")
            line("平均任务等值 · \(work.pricedTurns) 条", work.meanCost.map { usd($0) } ?? "—")
                .help("仅含区间内结束、有完整价格的主任务")
            line("执行工具 / 等待确认", work.turns > 0 ? duration(Int(work.toolSeconds)) + " / " + duration(Int(work.waitSeconds)) : "—")
            line("子任务用量占比", data.hasUsage ? pct(Double(data.children.total) / Double(data.usage.total)) : "—")
            Text("耗时按区间内已结束的主任务统计").font(.caption2).foregroundStyle(.secondary)
        }.padding(14).tile()
    }
    private func line(_ name: String, _ value: String) -> some View {
        HStack { Text(name).opacity(0.8); Spacer(); Text(value) }.font(.caption)
    }
}

struct ActivityYear: View {
    @EnvironmentObject var flow: Flow
    let source: Snapshot
    @Binding var selection: Date?
    @State private var hovered: Date?
    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: flow.now)
        let weekday = (cal.component(.weekday, from: today) + 5) % 7
        let first = cal.date(byAdding: .day, value: -364 - weekday, to: today)!
        let data = source.insights(from: first, to: today, now: flow.now)
        let maximum = max(1, data.days.values.map(\.total).max() ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("年度活动").font(.headline)
                Text("近 53 周").foregroundStyle(.secondary)
                Spacer()
                if let d = hovered ?? selection {
                    Text(d.formatted(.dateTime.year().month().day()) + "  " + (data.days[d].map { $0.total.formatted() + " tok" } ?? "无记录"))
                } else { Text("有记录 \(data.days.count) 天").foregroundStyle(.secondary) }
            }
            GeometryReader { g in
                let w = g.size.width / 53, h = g.size.height / 7
                Canvas { context, _ in
                    for index in 0..<(365 + weekday) {
                        let date = cal.date(byAdding: .day, value: index, to: first)!
                        let rect = CGRect(x: CGFloat(index / 7)*w, y: CGFloat(index % 7)*h, width: w-3, height: h-3)
                        let path = Path(roundedRect:rect, cornerRadius:3)
                        let value = data.days[date]?.total ?? 0
                        let a = sqrt(Double(value) / Double(maximum))
                        context.fill(path, with: .color(value > 0 ? .sea.opacity(0.23 + 0.77*a) : .ink.opacity(0.065)))
                        if date == hovered || date == selection { context.stroke(path, with:.color(.ink), lineWidth:1.4) }
                    }
                }.contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case let .active(point) = phase { hovered = day(point, w, h, first, today) } else { hovered = nil }
                    }
                    .onTapGesture { point in
                        guard let date = day(point, w, h, first, today) else { return }
                        selection = selection == date ? nil : date
                    }
            }.frame(height: 100)
            HStack {
                Text(first.formatted(.dateTime.year().month()))
                Spacer()
                Text("深色为空白日期 · 点选日期查看用量")
                Spacer()
                Text(today.formatted(.dateTime.year().month()))
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(15).tile()
    }
    private func day(_ point: CGPoint, _ w: CGFloat, _ h: CGFloat, _ first: Date, _ today: Date) -> Date? {
        guard w > 0 && h > 0 else { return nil }
        let index = Int(point.x / w)*7 + Int(point.y / h)
        guard let date = Calendar.current.date(byAdding:.day, value:index, to:first), date <= today else { return nil }
        return date
    }
}
