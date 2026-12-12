import Foundation

/// Bounded request history for the current turn, independent of daily aggregates.
package struct CacheHistory: Equatable {
    package private(set) var requests = [Usage]()
    package private(set) var compacted: Date?
    package private(set) var before: Double?
    package private(set) var after: Double?
    private var awaiting = false

    mutating func add(_ usage: Usage) {
        guard usage.measure.requestsKnown, usage.measure.requests == 1 else { return }
        if awaiting { after = usage.cacheRatio; awaiting = false }
        requests.append(usage)
        if requests.count > 10 { requests.removeFirst() }
    }

    mutating func compact(_ date: Date) {
        compacted = date
        before = requests.last?.cacheRatio
        after = nil
        awaiting = true
    }

    package func ratio(_ count: Int) -> Double? {
        guard count > 0, requests.count >= count else { return nil }
        let total = requests.suffix(count).reduce(Usage(),+)
        return total.measure.readKnown ? total.cacheRatio : nil
    }
}

/// Fixed rolling five minutes. Idle seconds belong to the window too.
struct RecentUsage: Equatable {
    var seconds = [Int:Usage]()
    private var latest = Int.min
    mutating func add(_ value: Usage, date: Date) {
        let stamp = Int(date.timeIntervalSince1970)
        latest = max(latest,stamp)
        guard stamp > latest - 300 else { return }
        if seconds.count >= 360 {
            seconds = seconds.filter { $0.key > latest - 300 }
        }
        seconds[stamp] = seconds[stamp, default:Usage()] + value
    }
    mutating func merge(_ other: Self) {
        for (stamp, value) in other.seconds { add(value,date:Date(timeIntervalSince1970:Double(stamp))) }
    }
    func total(_ now: Date) -> Usage {
        let end = Int(now.timeIntervalSince1970)
        guard latest > end-300 else { return Usage() }
        return seconds.reduce(Usage()) { result, item in
            (end-299...end).contains(item.key) ? result + item.value : result
        }
    }
}

extension Snapshot {
    package func recentUsage(_ now: Date) -> Usage {
        sessions.reduce(Usage()) { $0 + $1.recent.total(now) }
    }

    package func priorCycles(_ limit: Limit) -> [(Date,Equivalent)] {
        guard let key = Cycle(limit) else { return [] }
        let cycles = sessions.filter { $0.source == .codex }.flatMap(\.samples.keys)
            .filter { $0.minutes == key.minutes && $0.reset < key.reset && !$0.matches(key) }
            .sorted { $0.reset > $1.reset }
        var seen = Set<Cycle>(), result = [(Date,Equivalent)]()
        for cycle in cycles where !seen.contains(cycle) {
            var sample = Sample()
            for s in sessions where s.source == .codex {
                for (c, part) in s.samples where c.matches(cycle) && !seen.contains(c) { sample = sample + part }
            }
            seen.formUnion(cycles.filter { cycle.matches($0) })
            guard sample.amount.priced > 0 else { continue }
            var estimate = Equivalent()
            estimate.used = sample.amount
            if sample.lowest <= 1, sample.highest >= 1, sample.highest <= 100,
               sample.amount.unknown == 0, !indexing, issue == nil {
                estimate.total = sample.amount.dollars * 100 / sample.highest
            }
            result.append((cycle.reset,estimate))
            if result.count == 3 { break }
        }
        return result
    }
}
