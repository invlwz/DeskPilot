import Foundation

// Monotonic clock. Keep the protocol's 18 s deadline independent of wall-clock changes.
struct InputWindow {
    let start: TimeInterval
    private(set) var hits = 0
    private var last: TimeInterval?
    private var epoch: Int?
    init(start: TimeInterval) {
        self.start = start
    }

    func expired(_ now: TimeInterval) -> Bool { now - start >= 16 }
    func offerConfirmation(_ now: TimeInterval) -> Bool { now - start >= 5 }
    mutating func sample(_ signal: Signal, at now: TimeInterval, epoch: Int, connected: Bool) -> Bool {
        if self.epoch != epoch || now - (last ?? now) > 1.5 { hits = 0 }
        last = now
        self.epoch = epoch
        hits = connected && signal == .here && !expired(now) ? hits + 1 : 0
        return hits >= 2
    }
}

struct MirrorStability {
    private var since: TimeInterval?
    private var previous: TimeInterval?
    private var epoch: Int?
    mutating func ready(at now: TimeInterval, epoch: Int, paired: Bool,
                        confirmed: Bool, inTransaction: Bool) -> Bool {
        guard paired && confirmed && !inTransaction else {
            self = MirrorStability()
            return false
        }
        if self.epoch != epoch || now - (previous ?? now) > 1 { since = nil }
        self.epoch = epoch
        previous = now
        if since == nil { since = now }
        return now - (since ?? now) >= 4
    }
}
