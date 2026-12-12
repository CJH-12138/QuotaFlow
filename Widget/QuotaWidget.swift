import SwiftUI
import WidgetKit

struct SummaryEntry: TimelineEntry {
    let date: Date
    let data: WidgetSnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> SummaryEntry {
        SummaryEntry(date:.now, data: WidgetSnapshot(date:.now, source:"QuotaFlow"))
    }
    private func entry() -> SummaryEntry {
        let snapshot = WidgetSnapshot.file.flatMap { try? Data(contentsOf:$0) }
            .flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from:$0) }
        return SummaryEntry(date:.now, data:snapshot)
    }
    func getSnapshot(in context: Context, completion: @escaping (SummaryEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SummaryEntry>) -> Void) {
        completion(Timeline(entries:[entry()], policy:.after(Date().addingTimeInterval(900))))
    }
}
struct WidgetBody: View {
    @Environment(\.widgetFamily) var family
    let entry: SummaryEntry
    var body: some View {
        Group {
            if let data = entry.data {
                WidgetFace(data:data, medium:family == .systemMedium, now:entry.date)
            } else {
                VStack(alignment:.leading, spacing:8) {
                    Text("QuotaFlow").font(.headline)
                    Text("打开余量，更新本机快照").font(.caption)
                }
            }
        }.containerBackground(.fill.tertiary, for: .widget)
    }
}
@main struct QuotaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind:"QuotaFlowSummary", provider:Provider()) { entry in
            WidgetBody(entry:entry)
        }
        .configurationDisplayName("余量 · QuotaFlow")
        .description("查看所选工具的额度、今日用量和缓存命中率。")
        .supportedFamilies([.systemSmall,.systemMedium])
    }
}
