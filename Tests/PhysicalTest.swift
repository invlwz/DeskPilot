import Foundation
@main struct PhysicalTest {
    static func main() {
        var p = PhysicalPolicy()
        func see(_ time:Double, _ present:Bool, other:Bool=false, safe:Bool=true) {
            p.observe(present:present,other:other,safe:safe,now:time)
        }
        see(0,false); see(5,false); precondition(!p.armed && p.mac == nil)
        see(6,true); see(9,true); precondition(p.mac == true)
        see(10,false); see(11,true); precondition(p.mac == nil)
        see(13.5,true); precondition(p.mac == true)
        see(14,false); see(16,false); precondition(p.mac == false)
        see(17,true); see(17.5,false); see(18,true); see(20,true); precondition(p.mac == nil)
        see(21,true); precondition(p.mac == true)
        see(22,false,safe:false); see(35,false,safe:false); precondition(p.mac == nil)
        see(36,false); see(38,false); precondition(p.mac == false)
        see(39,false,other:true); see(45,false); precondition(!p.armed && p.mac == nil)
        var trial=ButtonTrial.waiting
        trial.observe(true);trial.observe(nil);trial.observe(true)
        precondition(trial == .waiting)
        trial.observe(false);trial.observe(nil)
        precondition(trial == .away)
        trial.observe(true)
        precondition(trial == .returned)
        trial = .waiting
        trial.confirmRoundTrip(mac:nil)
        precondition(trial == .waiting)
        trial.confirmRoundTrip(mac:true)
        precondition(trial == .connected)
        print("PASS physical switch policy and guided trial")
    }
}
