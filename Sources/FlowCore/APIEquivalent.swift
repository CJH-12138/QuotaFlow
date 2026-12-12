import Foundation

/// Standard USD token rates checked 2026-12-12. The app never contacts a pricing service.
/// https://developers.openai.com/api/docs/pricing
/// https://developers.openai.com/api/docs/models/gpt-6.2-astra
package struct APIAmount: Equatable {
    package var dollars = 0.0
    package var inputCost = 0.0, outputCost = 0.0, readCost = 0.0, writeCost = 0.0
    package var cacheSavings = 0.0
    package var priced = 0
    package var unknown = 0

    package init() {}

    init(_ usage: Usage, model: String, hourWrites: Int = 0) {
        guard usage.input >= 0, usage.output >= 0, usage.cached >= 0, usage.written >= 0,
              usage.cached + usage.written <= usage.input, usage.total == usage.input + usage.output,
              (0...usage.written).contains(hourWrites) else { unknown = usage.total; return }
        if model.hasPrefix("claude-") || model.hasPrefix("gemini-") {
            let rates: (Double, Double)
            switch model {
            case "gemini-4-neon": rates = (3, 0.15)
            case "gemini-4-hydrogen", "gemini-4-hydrogen-tiered-high": rates = (1.5, 0.075)
            case "claude-opus-5-5", "claude-opus-5-5-high", "claude-opus-5-5-medium": rates = (4, 0.2)
            case "claude-sonnet-5-5", "claude-sonnet-5-5-medium", "claude-sonnet-5": rates = (2, 0.1)
            case "claude-haiku-5-5": rates = usage.input > 100_000 ? (0.5, 0.05) : (0.1, 0.01)
            case "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6",
                 "claude-opus-4-5", "claude-opus-4-5-20251101": rates = (5, 0.5)
            case "claude-sonnet-4-6", "claude-sonnet-4-5", "claude-sonnet-4-5-20250929",
                 "claude-sonnet-4-20250514": rates = (3, 0.3)
            case "claude-haiku-4-5", "claude-haiku-4-5-20251001": rates = (1, 0.1)
            default: unknown = usage.total; return
            }
            let fresh = Double(usage.input - usage.cached - usage.written)
            let writes = Double(usage.written - hourWrites) * 1.25 + Double(hourWrites) * 2
            inputCost = fresh * rates.0 / 1e6
            outputCost = Double(usage.output) * 5 * rates.0 / 1e6
            readCost = Double(usage.cached) * rates.1 / 1e6
            writeCost = writes * rates.0 / 1e6
            dollars = inputCost + outputCost + readCost + writeCost
            cacheSavings = Double(usage.input) * rates.0 / 1e6 - inputCost - readCost - writeCost
            priced = usage.total
            return
        }
        let input: Double
        switch model.lowercased() {
        case "gpt-6.2-astra", "gpt-6.3-astra": input = 8
        case "gpt-6.2-sol": input = 2
        default: unknown = usage.total; return
        }
        // The threshold is per response, never per day or per session.
        let long = usage.input > 272_000
        let ordinary = usage.input - usage.cached - usage.written
        let rate = input * (long ? 2 : 1) / 1e6
        inputCost = Double(ordinary) * rate
        readCost = Double(usage.cached) * rate * 0.05
        writeCost = Double(usage.written) * rate * 1.25
        outputCost = Double(usage.output) * input * (long ? 7.5 : 5) / 1e6
        dollars = inputCost + outputCost + readCost + writeCost
        cacheSavings = Double(usage.cached) * rate * 0.95 - Double(usage.written) * rate * 0.25
        priced = usage.total
    }

    static func + (a: Self, b: Self) -> Self {
        var result = a
        result.dollars += b.dollars
        result.inputCost += b.inputCost
        result.outputCost += b.outputCost
        result.readCost += b.readCost
        result.writeCost += b.writeCost
        result.cacheSavings += b.cacheSavings
        result.priced += b.priced
        result.unknown += b.unknown
        return result
    }
}

struct Cycle: Hashable {
    let minutes: Int
    let reset: Date

    init?(_ window: Limit) {
        guard let minutes = window.minutes, minutes > 0, let reset = window.resets else { return nil }
        self.minutes = minutes
        self.reset = reset
    }

    // Reset timestamps supplied by concurrent clients can differ by a few seconds.
    func matches(_ other: Self) -> Bool {
        minutes == other.minutes && abs(reset.timeIntervalSince(other.reset)) <= min(60, Double(minutes) * 3)
    }
}

struct Sample: Equatable {
    var amount = APIAmount()
    var lowest = Double.infinity
    var highest = 0.0

    static func + (a: Self, b: Self) -> Self {
        Self(amount: a.amount + b.amount, lowest: min(a.lowest, b.lowest), highest: max(a.highest, b.highest))
    }
}

package struct Equivalent: Equatable {
    package var used = APIAmount()
    package var project = APIAmount()
    package var total: Double?
    package var remaining: Double? { total.map { max(0, $0 - used.dollars) } }
}

extension Snapshot {
    package func equivalent(for window: Limit, at now: Date, projectID: String? = nil) -> Equivalent? {
        guard let key = Cycle(window), window.valid(now) else { return nil }
        var sample = Sample()
        var result = Equivalent()
        let scope = projectID.map { Set(filtered(project: $0).sessions.map(\.id)) } ?? []
        for session in sessions where session.source == .codex {
            for (cycle, part) in session.samples where key.matches(cycle) {
                sample = sample + part
                if scope.contains(session.id) { result.project = result.project + part.amount }
            }
        }
        result.used = sample.amount
        // Extrapolate only from a cycle observed from its beginning, with complete pricing.
        if !indexing, issue == nil, sample.lowest <= 1, sample.highest <= window.used + 1,
           window.used >= 1, window.used <= 100, result.used.unknown == 0, result.used.priced > 0 {
            result.total = result.used.dollars * 100 / window.used
        }
        return result
    }
}
