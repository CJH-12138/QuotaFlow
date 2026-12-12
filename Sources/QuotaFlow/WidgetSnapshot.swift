import Foundation
import SwiftUI

/// Shared with WidgetKit. No paths, conversation IDs, messages or account identifiers.
struct WidgetSnapshot: Codable, Equatable {
    struct Window: Codable, Equatable {
        var name: String
        var remaining: Int
        var expiry: Date?
    }
    var date: Date
    var source: String
    var windows: [Window] = []
    var tokens = "—"
    var cache = "—"
    var active = 0
    var pending = 0
    static var file: URL? {
        guard let group = Bundle.main.infoDictionary?["QuotaFlowGroup"] as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("summary-v1.json")
    }
}

struct WidgetFace: View {
    let data: WidgetSnapshot
    let medium: Bool
    let now: Date

    var body: some View {
        let fresh = Calendar.current.isDate(data.date, inSameDayAs: now)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(data.source).font(.headline).lineLimit(1)
                Spacer(minLength: 2)
                Text(data.date, style: .time).font(.caption2).opacity(0.7)
            }
            HStack(spacing: 14) {
                if data.windows.isEmpty {
                    Text("暂无额度快照").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(data.windows.prefix(2).enumerated()), id: \.offset) { i, w in
                        let valid = w.expiry.map { now < $0 } ?? fresh
                        let tint: Color = w.remaining <= 10 ? .orange : (i == 0 ? .mint : .purple)
                        VStack(alignment:.leading, spacing:3) {
                            Text(w.name + "剩余").font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
                            Text(valid ? "\(w.remaining)%" : "—").font(.system(size:22, weight:.semibold, design:.rounded))
                            GeometryReader { g in
                                Capsule().fill(.secondary.opacity(0.24))
                                    .overlay(alignment:.leading) {
                                        Capsule().fill(tint).frame(width:valid ? g.size.width * Double(w.remaining)/100 : 0)
                                    }
                            }.frame(height:5)
                        }.frame(maxWidth: .infinity, alignment:.leading)
                    }
                }
                if medium {
                    Spacer(minLength: 1)
                    VStack(alignment:.trailing, spacing:6) {
                        let recent = (0...300).contains(now.timeIntervalSince(data.date))
                        Text((recent ? String(data.active) : "—") + " 进行中")
                        Text((recent ? String(data.pending) : "—") + " 待确认").foregroundStyle(data.pending > 0 ? Color.orange : .secondary)
                    }.font(.caption)
                }
            }
            HStack {
                Text("今日 " + (fresh ? data.tokens : "—"))
                Spacer(minLength: 2)
                Text("缓存 " + (fresh ? data.cache : "—"))
            }.font(.caption).lineLimit(1).minimumScaleFactor(0.68)
        }.monospacedDigit()
    }
}
