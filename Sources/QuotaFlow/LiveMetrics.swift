import AppKit
import SwiftUI
import FlowCore

func cacheText(_ usage: Usage) -> String {
    if let ratio = usage.cacheRatio { return pct(ratio,digits:2) }
    return usage.total == 0 ? "待采样" : "无读数"
}

func copyMetric(_ value: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType:.string)
}

struct ContextMeter: View {
    let turn: Turn
    var body: some View {
        if let ratio = turn.occupancy, let used = turn.context, let limit = turn.capacity {
            let color: Color = ratio >= 0.95 ? .salmon : ratio >= 0.85 ? .amber : ratio >= 0.7 ? .yellow : .sea
            HStack(spacing:7) {
                Text("上下文约 " + pct(ratio)).foregroundStyle(color).fixedSize()
                GeometryReader { g in
                    Capsule().fill(Color.ink.opacity(0.14)).overlay(alignment:.leading) {
                        Capsule().fill(color).frame(width:g.size.width * ratio)
                    }
                }.frame(height:4)
                Text(countText(used) + " / " + countText(limit)).fixedSize()
            }.font(.system(size:10.5,weight:.medium)).monospacedDigit()
                .help("按最近一次请求总量估算 · \(used.formatted()) / \(limit.formatted())")
        }
    }
}

struct RequestCache: View {
    let session: Session
    var body: some View {
        let history = session.turn.cache
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("缓存命中率").font(.headline)
                Spacer()
                Text("会话累计 " + cacheText(session.lifetime)).foregroundStyle(Color.sea)
            }
            HStack {
                ForEach([1,5,10],id:\.self) { n in
                    Figure(title:n == 1 ? "最近一次" : "近 \(n) 次", text:history.ratio(n).map { pct($0,digits:2) } ??
                        (history.requests.count < n ? "样本不足" : "无读数"))
                }
            }
            if let date = history.compacted {
                Text("上次压缩 " + date.formatted(.dateTime.hour().minute()) +
                     "   压缩前 " + pct(history.before,digits:2) + " → 压缩后 " + pct(history.after,digits:2))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct PaceReport: View {
    @EnvironmentObject var flow: Flow
    let scope: Snapshot
    var body: some View {
        let recent = scope.recentUsage(flow.now)
        let valid = recent.total > 0 && !scope.indexing
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("实时消耗").font(.headline)
                Spacer()
                Text("近 5 分钟 · 含空闲时间").font(.caption).foregroundStyle(.secondary)
            }
            if valid {
                HStack {
                    Figure(title:"输入 / 分钟",text:recent.measure.inputKnown ? countText(recent.input/5) : "无读数",color:.sea)
                    Figure(title:"输出 / 分钟",text:recent.measure.outputKnown ? countText(recent.output/5) : "无读数",color:.lavender)
                    if !flow.prefs.privacy {
                        Figure(title:"折合每小时",text:recent.api.priced > 0 ?
                            (recent.api.unknown > 0 ? "≥" : "≈") + usd(recent.api.dollars*12) : "未定价")
                    }
                }
                Text("缓存命中 " + cacheText(recent) + "   ·   " + recent.total.formatted() + " Token")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            } else {
                Text(scope.indexing ? "正在汇总本机记录" : "近 5 分钟暂无用量记录").foregroundStyle(.secondary)
            }
        }.padding(14).tile()
    }
}

struct CacheOverview: View {
    let data: Insight
    let yesterday: Usage
    let today: Usage
    var body: some View {
        let u = data.usage
        VStack(alignment:.leading,spacing:10) {
            Text("缓存效率").font(.headline)
            HStack {
                Figure(title:"所选区间",text:cacheText(u),color:.sea)
                Figure(title:"今日命中率",text:cacheText(today))
                if let a = today.cacheRatio, let b = yesterday.cacheRatio {
                    Figure(title:"较昨日 · 百分点",text:String(format:"%+.2f",(a-b)*100),color:a < b ? .amber : .sea)
                } else { Figure(title:"较昨日",text:"样本不足") }
            }
            if u.measure.coveredInput > 0 {
                HStack {
                    Figure(title:"有效样本未命中",text:countText(u.measure.coveredInput-u.cached))
                    Figure(title:"输入覆盖率",text:u.input > 0 ? pct(Double(u.measure.coveredInput)/Double(u.input)) : "—")
                    Figure(title:"命中请求 / 有效请求",text:u.measure.measuredReads > 0 ? "\(u.measure.hits) / \(u.measure.measuredReads)" : "无读数")
                }
            }
        }.padding(14).tile()
    }
}

struct HourlyUsage: View {
    let data: Insight
    var body: some View {
        let peak = max(1,data.hours.values.max() ?? 0)
        VStack(alignment:.leading,spacing:10) {
            Text("小时分布 · 本地时间").font(.headline)
            HStack(alignment:.bottom,spacing:4) {
                ForEach(0..<24,id:\.self) { h in
                    let value = data.hours[h] ?? 0
                    VStack(spacing:4) {
                        RoundedRectangle(cornerRadius:3).fill(value > 0 ? Color.sea : Color.ink.opacity(0.16))
                            .frame(height:max(2,70*CGFloat(value)/CGFloat(peak)))
                        Text(String(h)).font(.caption2)
                    }.help("\(h) 时 · \(value.formatted()) Token")
                }
            }
        }.padding(14).tile()
    }
}
