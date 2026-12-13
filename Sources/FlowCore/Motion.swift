import CoreGraphics
import Foundation

/// The panel and its contents use the same bounded, gently damped progress.
/// A reversal starts at the last displayed frame, including partial expansion.
package enum IslandMotion {
    package static func interpolate(from: Double, to: Double, fraction: Double) -> Double {
        guard fraction > 0 else { return from }
        guard fraction < 1 else { return to }
        let x = fraction * 7.5
        let t = (1 - (1 + x) * exp(-x)) / (1 - 8.5 * exp(-7.5))
        return from + (to - from) * t
    }

    package static func orb(from compact: CGRect, to card: CGRect, progress: CGFloat) -> CGRect {
        let size = compact.width + (card.width - compact.width) * progress
        let centerX = compact.midX + (card.midX - compact.midX) * progress
        let centerY = compact.midY + (card.midY - compact.midY) * progress
        return CGRect(x: centerX - size / 2, y: centerY - size / 2, width: size, height: size)
    }
}

/// Keep the same text position across both island layouts and successive appends.
package struct LyricClock {
    package static let pause = 0.75
    private var session = ""
    private var text = ""
    private var start = 0.0
    private var duration = 0.0
    private var rate = 0.0

    package init() {}

    package mutating func elapsed(session: String, text: String, distance: Double, rate: Double, at now: Double) -> Double {
        let loop = Self.pause + distance / rate
        var time = 0.0
        if self.session == session, !self.text.isEmpty, text.hasPrefix(self.text) {
            time = max(0, now - start).truncatingRemainder(dividingBy: duration)
            if time > Self.pause { time = Self.pause + (time - Self.pause) * self.rate / rate }
        }
        self.text = text
        self.session = session
        self.rate = rate
        duration = loop
        start = now - time
        return time
    }
}

/// Presentation only. The log reducer, usage counters and task selection never wait for these deadlines.
package struct ExecutionFeedback: Equatable {
    private var sessionID: String?
    private var turn: Date?
    private var tools = 0
    private var executing = false
    private var bridgeUntil: TimeInterval?
    package private(set) var pulseUntil: TimeInterval?
    package private(set) var heldTitle: String?

    package init() {}

    package var deadline: TimeInterval? { bridgeUntil ?? pulseUntil }

    package mutating func update(_ session: Session?, stage: Stage, at time: TimeInterval) {
        guard let session, stage == .working || stage == .thinking else {
            self = Self()
            return
        }
        let count = session.turn.work.tools
        let running = stage == .working && session.executionTitle != nil
        let sameTurn = sessionID == session.id && turn == session.start
        if !sameTurn {
            self = Self()
            sessionID = session.id
            turn = session.start
        }
        if let end = pulseUntil, time >= end { pulseUntil = nil }
        if let end = bridgeUntil, time >= end {
            bridgeUntil = nil
            heldTitle = nil
        }
        // A call and its result can arrive in a single file notification.
        if sameTurn && (count > tools || (running && !executing && bridgeUntil == nil)) {
            pulseUntil = time + 0.25
        }
        if running {
            bridgeUntil = nil
            heldTitle = session.executionTitle
        } else if executing && stage == .thinking && session.source == .codex {
            // The desktop client writes background ownership just after the foreground result.
            bridgeUntil = time + 0.05
        } else if bridgeUntil == nil || stage != .thinking {
            bridgeUntil = nil
            heldTitle = nil
        }
        tools = count
        executing = running
    }

    package func display(_ stage: Stage) -> Stage {
        stage == .thinking && bridgeUntil != nil ? .working : stage
    }
}
