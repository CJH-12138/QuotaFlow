import Foundation

/// Missing measurements never contribute synthetic zeros to a ratio.
package struct Measurements: Equatable {
    package var requests = 0, measuredReads = 0, hits = 0
    package var coveredInput = 0, reasoning = 0
    package var inputKnown = true, outputKnown = true, readKnown = true, writeKnown = true
    package var reasoningKnown = true, requestsKnown = true

    mutating func count(input: Int?, cached: Int?, written: Int?, output: Int?, reasoning: Int?, request: Bool) {
        let valid = input.map { $0 >= 0 } == true
        inputKnown = valid
        outputKnown = output.map { $0 >= 0 } == true
        writeKnown = written.map { $0 >= 0 && $0 <= (input ?? 0) } == true
        readKnown = valid && cached.map { $0 >= 0 && $0 <= (input ?? 0) - max(0, written ?? 0) } == true
        reasoningKnown = reasoning.map { $0 >= 0 && $0 <= (output ?? 0) } == true
        self.reasoning = reasoningKnown ? reasoning ?? 0 : 0
        requestsKnown = request
        requests = request ? 1 : 0
        if readKnown {
            coveredInput = input ?? 0
            if request { measuredReads = 1; hits = (cached ?? 0) > 0 ? 1 : 0 }
        }
    }

    static func + (a: Self, b: Self) -> Self {
        Self(requests: a.requests+b.requests, measuredReads: a.measuredReads+b.measuredReads,
             hits: a.hits+b.hits, coveredInput: a.coveredInput+b.coveredInput,
             reasoning: a.reasoning+b.reasoning, inputKnown: a.inputKnown && b.inputKnown,
             outputKnown: a.outputKnown && b.outputKnown, readKnown: a.readKnown && b.readKnown,
             writeKnown: a.writeKnown && b.writeKnown, reasoningKnown: a.reasoningKnown && b.reasoningKnown,
             requestsKnown: a.requestsKnown && b.requestsKnown)
    }
}

extension Usage {
    package var cacheRatio: Double? {
        guard measure.coveredInput > 0, cached >= 0, cached <= measure.coveredInput else { return nil }
        return Double(cached) / Double(measure.coveredInput)
    }
    package var requestHitRatio: Double? {
        guard measure.measuredReads > 0 else { return nil }
        return Double(measure.hits) / Double(measure.measuredReads)
    }
    package var ordinary: Int? {
        guard total > 0, measure.inputKnown, measure.readKnown, measure.writeKnown, input >= cached + written else { return nil }
        return input - cached - written
    }
    package var averageRequest: Double? {
        guard measure.requestsKnown, measure.requests > 0 else { return nil }
        return Double(total) / Double(measure.requests)
    }
    package var priceCoverage: Double? { total > 0 ? Double(api.priced) / Double(total) : nil }
}

package struct Work: Equatable {
    package var completed = 0, stopped = 0, failed = 0, timed = 0
    package var elapsed = 0.0, toolSeconds = 0.0, waitSeconds = 0.0
    package var tools = 0, compactions = 0
    package var pricedTurns = 0, dollars = 0.0
    package var meanCost: Double? { pricedTurns > 0 ? dollars / Double(pricedTurns) : nil }
    package var turns: Int { completed + stopped + failed }
    package var mean: Double? { timed > 0 ? elapsed / Double(timed) : nil }
    static func + (a: Self, b: Self) -> Self {
        Self(completed:a.completed+b.completed, stopped:a.stopped+b.stopped, failed:a.failed+b.failed,
             timed:a.timed+b.timed, elapsed:a.elapsed+b.elapsed, toolSeconds:a.toolSeconds+b.toolSeconds,
             waitSeconds:a.waitSeconds+b.waitSeconds, tools:a.tools+b.tools, compactions:a.compactions+b.compactions,
             pricedTurns:a.pricedTurns+b.pricedTurns, dollars:a.dollars+b.dollars)
    }
}

package struct Turn: Equatable {
    package var work = Work()
    package var cache = CacheHistory()
    package var context: Int?, capacity: Int?
    package var completedSteps = 0, plannedSteps = 0
    package var activeStep = ""
    package var lastRate: Double?
    private var generated = 0, generationTime = 0.0
    private var request: Date?, tool: Date?, waiting: Date?
    var closed = false
    package init(start: Date? = nil) { request = start }
    package var averageRate: Double? { generationTime > 0 ? Double(generated) / generationTime : nil }
    package var occupancy: Double? {
        guard let context, let capacity, context >= 0, capacity > 0, context <= capacity else { return nil }
        return Double(context) / Double(capacity)
    }
    mutating func beginRequest(_ date: Date) {
        if !closed { request = date }
    }
    mutating func measure(output: Int, at date: Date) {
        defer { request = nil }
        guard let start = request, output > 0 else { return }
        let seconds = date.timeIntervalSince(start)
        guard seconds > 0, seconds < 3600 else { return }
        lastRate = Double(output) / seconds
        generated += output
        generationTime += seconds
    }
    mutating func startTool(at date: Date, approval: Bool = false) {
        if approval {
            if waiting == nil { waiting = date }
        } else {
            work.tools += 1
            if tool == nil { tool = date }
        }
    }
    mutating func returned(_ date: Date, approval: Bool = false) {
        if approval {
            if let waiting { work.waitSeconds += max(0, date.timeIntervalSince(waiting)) }
            waiting = nil
        } else {
            if let tool { work.toolSeconds += max(0, date.timeIntervalSince(tool)) }
            tool = nil
        }
        if waiting == nil && tool == nil { beginRequest(date) }
    }
    package func times(at date: Date) -> Work {
        var result = work
        if let waiting { result.waitSeconds += max(0, date.timeIntervalSince(waiting)) }
        if let tool { result.toolSeconds += max(0, date.timeIntervalSince(tool)) }
        return result
    }
}

extension Session {
    package var lifetime: Usage { days.values.reduce(Usage(), +) }
    package var requestRate: Double? { phase == .done ? turn.averageRate : phase.live ? turn.lastRate : nil }
    mutating func closeTurn(_ phase: Stage, at date: Date) {
        guard !turn.closed, let start, date >= start else { return }
        turn.closed = true
        turn.returned(date, approval: true)
        turn.returned(date)
        var work = turn.work
        work.elapsed = date.timeIntervalSince(start)
        work.timed = 1
        if usage.total > 0, usage.api.priced == usage.total, usage.api.unknown == 0 {
            work.pricedTurns = 1
            work.dollars = usage.api.dollars
        }
        switch phase {
        case .done: work.completed = 1
        case .stopped: work.stopped = 1
        case .failed: work.failed = 1
        default: return
        }
        let day = Calendar.current.startOfDay(for: date)
        outcomes[day] = outcomes[day, default: Work()] + work
    }
}

package struct Insight: Equatable {
    package var days: [Date: Usage] = [:]
    package var usage = Usage(), children = Usage()
    package var work = Work()
    package var projects = [String: Usage](), models = [String: Usage]()
    package var tools = [AgentSource: Usage](), sessions = [String: Usage]()
    package var missing = 0
    package var hours = [Int:Int]()
    package var live = 0, waiting = 0
    package var hasUsage: Bool { usage.total > 0 }
    package var partial: Bool { missing > 0 || !usage.measure.readKnown }
}

extension Snapshot {
    /// Children are attributed to their root workspace. Account limits stay account-wide.
    package func filtered(project: String?, sessionID: String? = nil) -> Snapshot {
        guard project != nil || sessionID != nil else { return self }
        var copy = self
        let index = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        copy.sessions = sessions.filter { item in
            var current = item
            var visited = Set<String>()
            while let parent = current.parent, visited.insert(parent).inserted, let root = index[parent] { current = root }
            return (project == nil || current.projectID == project) && (sessionID == nil || item.id == sessionID)
        }
        return copy
    }

    package func insights(from first: Date, to last: Date, now: Date, calendar: Calendar = .current) -> Insight {
        var result = Insight()
        let start = calendar.startOfDay(for: first), end = calendar.startOfDay(for: last)
        let index = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for s in sessions {
            var root = s
            var visited = Set<String>()
            while let parent = root.parent, visited.insert(parent).inserted, let next = index[parent] { root = next }
            if s.parent == nil {
                if s.stage(now) == .waiting { result.waiting += 1 }
                else if s.stage(now).live { result.live += 1 }
                for (date, item) in s.outcomes where date >= start && date <= end { result.work = result.work + item }
            }
            let updated = calendar.startOfDay(for: s.updated)
            if s.days.isEmpty && updated >= start && updated <= end { result.missing += 1 }
            for (date, value) in s.days where date >= start && date <= end {
                result.usage = result.usage + value
                if let hours = s.hours[date] { result.hours.merge(hours,uniquingKeysWith:+) }
                if s.parent != nil { result.children = result.children + value }
                result.days[date] = (result.days[date] ?? Usage()) + value
                result.projects[root.projectID] = (result.projects[root.projectID] ?? Usage()) + value
                result.tools[s.source] = (result.tools[s.source] ?? Usage()) + value
                result.sessions[s.id] = (result.sessions[s.id] ?? Usage()) + value
                for (key, sum) in s.models[date] ?? [:] { result.models[key] = (result.models[key] ?? Usage()) + sum }
            }
        }
        return result
    }
}
