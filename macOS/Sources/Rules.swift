import Foundation

enum Signal:String { case here="Here", away="Away", unknown="Unknown" }
enum Frame: Equatable {
    case input(UInt16), empty, invalid
    init(_ b:[UInt8]) {
        if b.starts(with:[0x6e,0x80,0xbe]) { self = .empty; return }
        guard b.count==11, b.starts(with:[0x6e,0x88,2,0,0x60,0]), b.reduce(UInt8(0x50),^)==0 else { self = .invalid; return }
        self = .input(UInt16(b[8])<<8 | UInt16(b[9]))
    }
}
struct Calibration {
    let local:UInt16
    let other:UInt16?
    let nullMeansAway:Bool
    func signal(_ frame:Frame)->Signal {
        switch frame {
        case .input(let n) where local != 0 && n==local: return .here
        case .input(let n) where n==other: return .away
        case .empty where nullMeansAway: return .away
        default: return .unknown
        }
    }
}
enum Role:String { case extended, autoDisabled, manualDisabled }
enum Action:String { case disableHKC, restoreHKC }
struct Decision {
    private(set) var streak=0
    private var previous:Role?
    mutating func reset(){ streak=0; previous=nil }
    mutating func accept(_ s:Signal,_ role:Role,_ threshold:Int)->Action? {
        if previous != role { reset(); previous=role }
        let back=role == .autoDisabled
        guard role != .manualDisabled, s == (back ? .here : .away) else { streak=0; return nil }
        streak+=1
        guard streak >= (back ? 2 : max(3,min(8,threshold))) else { return nil }
        reset()
        return back ? .restoreHKC : .disableHKC
    }
}
