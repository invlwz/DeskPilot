import Foundation

enum Readiness:String {
    case checking, ready, bind, extend, locked, busy, disabled, legacy, stale
    var permitsRequest:Bool { self == .ready || self == .legacy }
    var message:String {
        switch self {
        case .checking: return "正在核对对端"
        case .ready: return "对端已就绪"
        case .bind: return "请在对端绑定共享屏"
        case .extend: return "请在对端恢复双屏扩展"
        case .locked: return "请先解锁对端"
        case .busy: return "对端正在操作，请稍候"
        case .disabled: return "对端未开启电脑切换"
        case .legacy: return "对端为旧版，切换时核对"
        case .stale: return "对端状态已过期，等待更新"
        }
    }
}

struct ReadinessSample {
    var state:Readiness = .checking
    var received:TimeInterval
    func current(at time:TimeInterval) -> Readiness {
        if state == .legacy {return .legacy}
        return time-received > 4 ? .stale:state
    }
}
