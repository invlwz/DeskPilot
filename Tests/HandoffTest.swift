import Foundation

@main struct HandoffTests {
    static func main() {
        var v = InputWindow(start: 10)
        for n in 0...32 {
            let t = 10 + Double(n) * 0.4
            precondition(!v.sample(.away, at:t, epoch:1, connected:true))
        }
        precondition(v.offerConfirmation(15))
        precondition(!v.sample(.here, at:23.3, epoch:1, connected:true))
        precondition(!v.sample(.here, at:23.7, epoch:2, connected:false))
        precondition(!v.sample(.here, at:24.2, epoch:3, connected:true))
        precondition(v.sample(.here, at:24.7, epoch:3, connected:true))
        precondition(!v.sample(.here, at:26, epoch:3, connected:true))
        var m = MirrorStability()
        for i in 0...80 {
            let t = Double(i) / 4
            // A one-second HDMI dropout after link preparation, followed by a new display ID.
            let valid = m.ready(at:t,epoch:i<40 ? 1:2,paired:!(36..<40).contains(i),
                                confirmed:i>=25,inTransaction:i<=32)
            precondition(valid == (i >= 56))
        }
        precondition(!m.ready(at:21,epoch:3,paired:true,confirmed:true,inTransaction:false))
        precondition(!m.ready(at:30,epoch:3,paired:true,confirmed:true,inTransaction:false))
        for i in 0...45 {
            precondition(!m.ready(at:31+Double(i)/2,epoch:3,paired:true,confirmed:false,inTransaction:false))
        }
        print("PASS slow input, dropout, expiry, mirror hold, abort and stability")
    }
}
