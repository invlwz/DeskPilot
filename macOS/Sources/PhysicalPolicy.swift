import Foundation

// A headless framebuffer on its own cannot identify a desk. Only follow
// loss of a specific monitor observed during this login.
struct PhysicalPolicy {
    private(set) var armed = false
    private(set) var mac: Bool?
    private var candidate: Bool?
    private var since: TimeInterval = 0

    mutating func observe(present: Bool, other: Bool, safe: Bool, now: TimeInterval) {
        if other { self = PhysicalPolicy(); return }
        if present { armed = true }
        guard armed, safe else { candidate = nil; mac = nil; return }
        if candidate != present { candidate = present; since = now; mac = nil }
        if now - since >= (present ? 2.2 : 1.6) { mac = present }
    }
}

// Driven only by debounced observations. Time alone cannot prove that
// the user actually changed the monitor's input.
enum ButtonTrial {
    case idle, waiting, away, returned, connected
    mutating func observe(_ mac: Bool?) {
        if self == .waiting && mac == false {self = .away}
        else if self == .away && mac == true {self = .returned}
    }
    mutating func confirmRoundTrip(mac:Bool?) {
        if self == .waiting && mac == true {self = .connected}
    }
}
