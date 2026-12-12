import Foundation

struct QuotaPoint: Equatable {
    var date: Date
    var used: Double
    var reset: Date?
}

package struct Forecast: Equatable {
    package var halfHour: Double?, hour: Double?, hourlyRate: Double?
    package var exhaustion: Date?, atReset: Double?
    package var sampleCount = 0
    package var budget: Double?
    package var risk: Bool? {
        guard let atReset else { return nil }
        return atReset <= 0
    }
}

extension Session {
    mutating func track(_ limit: Limit, date: Date) {
        guard let minutes = limit.minutes, (0...100).contains(limit.used) else { return }
        let bucket = Int(date.timeIntervalSince1970 / 60)
        trend[minutes, default: [:]][bucket] = QuotaPoint(date: date, used: limit.used, reset: limit.resets)
        if trend[minutes]!.count > 100 {
            trend[minutes] = trend[minutes]!.filter { $0.key >= bucket - 75 }
        }
    }
}

extension Snapshot {
    package func forecast(_ limit: Limit, source: AgentSource, now: Date) -> Forecast {
        var result = Forecast()
        guard let minutes = limit.minutes, limit.valid(now), let latest = quotas[source]?.date,
              (0...600).contains(now.timeIntervalSince(latest)), !indexing, issues[source] == nil else { return result }
        var readings = quotas[source]?.trend[minutes] ?? [:]
        for s in sessions where s.source == source {
            for (bucket, point) in s.trend[minutes] ?? [:] {
                guard (0...4000).contains(latest.timeIntervalSince(point.date)),
                      abs((point.reset ?? .distantPast).timeIntervalSince(limit.resets ?? .distantPast)) <= 60,
                      readings[bucket].map({ $0.date < point.date }) ?? true else { continue }
                readings[bucket] = point
            }
        }
        let points = readings.values.sorted { $0.date < $1.date }
        guard let last = points.last, last.date == latest, points.count >= 3 else { return result }
        var lower = 0
        for i in 1..<points.count where points[i].used < points[i-1].used || points[i].date.timeIntervalSince(points[i-1].date) > 1200 {
            lower = i
        }
        let cycle = points[lower...]
        func delta(_ duration: Double) -> Double? {
            guard let sample = cycle.min(by: {
                abs(latest.timeIntervalSince($0.date) - duration) < abs(latest.timeIntervalSince($1.date) - duration)
            }), abs(latest.timeIntervalSince(sample.date) - duration) <= 180 else { return nil }
            return last.used - sample.used
        }
        result.sampleCount = cycle.count
        if let reset = limit.resets {
            result.budget = max(0,100-last.used) * 3600 / reset.timeIntervalSince(latest)
        }
        result.halfHour = delta(1800)
        result.hour = delta(3600)
        guard let first = cycle.first, cycle.count >= 4, latest.timeIntervalSince(first.date) >= 1620,
              let half = result.halfHour, half > 0, let reset = limit.resets else { return result }
        if let hour = result.hour, abs(hour - 2 * half) > max(2, hour * 0.55) { return result }
        let rate = result.hour ?? (2 * half)
        guard rate >= 0.01 else { return result }
        let remaining = max(0, 100 - last.used)
        result.hourlyRate = rate
        result.exhaustion = latest.addingTimeInterval(remaining * 3600 / rate)
        result.atReset = max(0, remaining - rate * reset.timeIntervalSince(latest) / 3600)
        return result
    }
}
