import AppKit

typealias ID = CGDirectDisplayID
let defaults=UserDefaults.standard
// Shared only with the verify and rollback helpers. Never repurpose the
// user's original binding while migrating or changing plans.
var runtimeDevice:[String:Any] { defaults.dictionary(forKey:"activeDevice") ?? [:] }
var targetUUID:String { runtimeDevice["shared"] as? String ?? "" }
func isKeep(_ i:ID)->Bool {
    guard let key=runtimeDevice["keep"] as? String, !key.isEmpty, key != targetUUID else {return false}
    return uuid(i)==key
}
func uuid(_ i:ID)->String {
    guard let u=CGDisplayCreateUUIDFromDisplayID(i)?.takeRetainedValue() else { return "" }
    return CFUUIDCreateString(nil,u) as String
}
func isShared(_ i:ID)->Bool { !targetUUID.isEmpty && uuid(i)==targetUUID }
func sidecar(_ i:ID)->Bool { CGDisplayVendorNumber(i)==0x6161706c && CGDisplayModelNumber(i)==0x69506164 }
func helper(_ i:ID)->Bool { CGDisplayVendorNumber(i)==0xf0f1 && CGDisplayModelNumber(i)==0xd501 }
func unlocked()->Bool {
    guard let s=CGSessionCopyCurrentDictionary() as? [String:Any] else { return false }
    return s["kCGSSessionOnConsoleKey"] as? Bool == true && s["CGSSessionScreenIsLocked"] as? Bool != true
}
struct Topology {
    let active:[ID], online:[ID]
    init(){
        var a=[ID](repeating:0,count:32), b=a, n:UInt32=0, m:UInt32=0
        guard CGGetActiveDisplayList(32,&a,&n) == .success, CGGetOnlineDisplayList(32,&b,&m) == .success else {
            active=[]; online=[]; return
        }
        active=Array(a.prefix(Int(n))); online=Array(b.prefix(Int(m)))
    }
    var description:String { "active=\(active) online=\(online) main=\(CGMainDisplayID()) "+online.map { "\($0):\(CGDisplayVendorNumber($0))/\(CGDisplayModelNumber($0))->\(CGDisplayMirrorsDisplay($0))" }.joined(separator:" ") }
    var extended:Bool {
        online.count==2 && Set(active)==Set(online) && online.contains(where:isShared) && online.contains(where:isKeep)
          && online.allSatisfy { CGDisplayIsInMirrorSet($0)==0 && CGDisplayIsAsleep($0)==0 && CGDisplayIsActive($0) != 0 }
    }
    // Only our own follower may mirror the bound Sidecar display. Never accept
    // an unrelated mirror, a fallback headless display, or a third desktop.
    var protectedPair:Bool {
        guard online.count==3,active.count==2,let k=online.first(where:isKeep),sidecar(k),
              let d=online.first(where:isShared), let v=online.first(where:helper), v==companionID(),
              Set(active)==Set([k,d]), CGDisplayMirrorsDisplay(v)==k,CGDisplayMirrorsDisplay(k)==0,
              CGDisplayIsInMirrorSet(d)==0 else {return false}
        return active.allSatisfy { CGDisplayIsAsleep($0)==0 && CGDisplayIsActive($0) != 0 }
    }
    func retained(_ keep:String)->Bool {
        guard let i=online.first(where:isKeep), uuid(i)==keep, online.filter(isKeep).count==1,
              active.count==1, let main=active.first, main==CGMainDisplayID(),
              online.allSatisfy({ isKeep($0) || helper($0) || isShared($0) }),
              !active.contains(where:isShared), !online.contains(where:{isShared($0) && CGDisplayIsInMirrorSet($0) != 0}) else { return false }
        if main==i { return online.filter(helper).allSatisfy { CGDisplayMirrorsDisplay($0)==i } }
        return helper(main) && CGDisplayMirrorsDisplay(i)==main
    }
}
struct Screen:Codable,Equatable {
    let id:ID, key:String, x:Int32, y:Int32, width:Int, height:Int, pw:Int, ph:Int, hz:Double, mode:Int32, rotation:Double
    init?(_ d:ID){
        guard let m=CGDisplayCopyDisplayMode(d), !uuid(d).isEmpty else { return nil }
        id=d; key=uuid(d); x=Int32(CGDisplayBounds(d).minX); y=Int32(CGDisplayBounds(d).minY)
        width=m.width; height=m.height; pw=m.pixelWidth; ph=m.pixelHeight
        hz=m.refreshRate; mode=m.ioDisplayModeID; rotation=CGDisplayRotation(d)
    }
    func matches(_ m:CGDisplayMode)->Bool {
        width==m.width && height==m.height && pw==m.pixelWidth && ph==m.pixelHeight && abs(hz-m.refreshRate)<0.05
    }
    func correct(_ d:ID)->Bool {
        guard let m=CGDisplayCopyDisplayMode(d) else { return false }
        return key==uuid(d) && x==Int32(CGDisplayBounds(d).minX) && y==Int32(CGDisplayBounds(d).minY) && matches(m) && rotation==CGDisplayRotation(d)
    }
}
typealias Enable = @convention(c) (CGDisplayConfigRef,ID,Bool)->Int32
let enableDisplay=symbol("CGSConfigureDisplayEnabled",Enable.self)
func configure(_ fn:(CGDisplayConfigRef)->Bool)->Bool {
    var c:CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&c) == .success,let cfg=c else {return false}
    guard fn(cfg) else { CGCancelDisplayConfiguration(cfg); return false }
    return CGCompleteDisplayConfiguration(cfg,.forSession) == .success
}
struct Layout:Codable,Equatable {
    let target:Screen, keep:Screen
    init?(){
        let t=Topology()
        guard t.extended, let h=t.online.first(where:isShared),let k=t.online.first(where:isKeep),
              let a=Screen(h),let b=Screen(k) else { return nil }
        target=a; keep=b
    }
    var correct:Bool {
        let t=Topology()
        guard t.extended, let h=t.online.first(where:isShared),let i=t.online.first(where:isKeep) else { return false }
        return target.correct(h) && keep.correct(i)
    }
    func mirrorSidecar()->Bool {
        guard unlocked(),Layout()==self,sidecar(keep.id) else {return false}
        let v=attachCompanion(Int32(keep.width),Int32(keep.height),Int32(keep.pw),Int32(keep.ph),keep.hz)
        guard v != 0 else {return false}
        for _ in 0..<20 {
            if Topology().online.contains(v) {break}
            usleep(50000)
        }
        let t=Topology()
        guard Set(t.online)==Set([target.id,keep.id,v]),helper(v),isShared(target.id),isKeep(keep.id),uuid(keep.id)==keep.key,
              t.active.contains(keep.id),CGDisplayIsAsleep(keep.id)==0,unlocked(),
              configure({ CGConfigureDisplayMirrorOfDisplay($0,v,keep.id) == .success }) else {releaseCompanion();return false}
        usleep(400000)
        guard Topology().protectedPair, unlocked() else {releaseCompanion();return false}
        return true
    }
    func disable(reuse:Bool=false)->Bool {
        guard let enableDisplay, unlocked() else {return false}
        if reuse {
            guard Topology().protectedPair else {return false}
        } else {
            guard Layout()==self else {return false}
            if sidecar(keep.id) && !mirrorSidecar() {return false}
        }
        let t=Topology()
        guard let d=t.active.first(where:isShared), let k=t.active.first(where:isKeep),
              uuid(k)==keep.key, uuid(d)==target.key, unlocked(),
              sidecar(k) ? t.protectedPair : t.extended,
              configure({enableDisplay($0,d,false)==0}) else {
            if !reuse && t.active.contains(where:isShared) {releaseCompanion()}
            return false
        }
        return true
    }
    func reconnectProtected()->Bool {
        guard reconnect() else {return false}
        for _ in 0..<50 {
            if Topology().protectedPair {return true}
            usleep(100000)
        }
        return false
    }
    // Resolve a previously verified ID even if absent from the online list.
    func reconnect()->Bool {
        guard target.key==targetUUID, let enableDisplay else {return false}
        let t=Topology()
        if t.active.contains(where:isShared) {return true}
        let mapped=CGDisplayGetDisplayIDFromUUID(CFUUIDCreateFromString(nil,target.key as CFString))
        let d=t.online.first(where:isShared) ?? (mapped==0 ? target.id : mapped)
        guard d != 0, !t.online.contains(d) || isShared(d), d==target.id || uuid(d)==target.key else {return false}
        return configure { enableDisplay($0,d,true)==0 }
    }
    func restore()->Bool {
        guard reconnect() else {return false}
        for _ in 0..<30 {
            if Topology().active.contains(where:isShared) {break}
            usleep(150000)
        }
        guard Topology().active.contains(where:isShared) else {return false}
        releaseCompanion()
        for j in 0..<24 {
            usleep(250000)
            if j==3 || j==10 || j==23 {
                if verifiedInNewProcess(true) {return true}
            }
            if correct {return true}
            if Topology().extended {break}
        }
        // Adjust only a verified pair, and only after the temporary mirror is gone.
        let t=Topology()
        guard t.extended, let h=t.online.first(where:isShared), let i=t.online.first(where:isKeep), uuid(i)==keep.key else {return false}
        let ok=configure { cfg in
            for (s,d) in [(target,h),(keep,i)] {
                guard let m=CGDisplayCopyDisplayMode(d), s.rotation==CGDisplayRotation(d) else {return false}
                if !s.matches(m) {
                    let opt=[kCGDisplayShowDuplicateLowResolutionModes as String:true] as CFDictionary
                    let modes=(CGDisplayCopyAllDisplayModes(d,opt) as? [CGDisplayMode] ?? []).filter(s.matches)
                    guard let match=modes.first(where:{$0.ioDisplayModeID==s.mode}) ?? modes.first,
                          CGConfigureDisplayWithDisplayMode(cfg,d,match,nil) == .success else {return false}
                }
                if CGConfigureDisplayOrigin(cfg,d,s.x,s.y) != .success {return false}
            }
            return true
        }
        guard ok else {return false}
        usleep(600000)
        return correct || verifiedInNewProcess(true)
    }
}

// A process which configured a mirror can temporarily see an obsolete online list.
extension Layout {
    func verifiedInNewProcess(_ extended:Bool)->Bool {
        guard let exe=Bundle.main.executableURL,let data=try? JSONEncoder().encode(self) else {return false}
        let p=Process()
        p.executableURL=exe
        p.arguments=["--verify",extended ? "pair":"ipad",data.base64EncodedString()]
        p.standardOutput=FileHandle.nullDevice
        p.standardError=FileHandle.nullDevice
        do {try p.run()} catch {return false}
        for _ in 0..<50 {
            if !p.isRunning {return p.terminationStatus==0}
            usleep(40000)
        }
        p.terminate()
        return false
    }
    static func verify(_ args:[String])->Never {
        guard args.count==4,let data=Data(base64Encoded:args[3]),let l=try? JSONDecoder().decode(Layout.self,from:data) else {exit(2)}
        let ok=args[2]=="pair" ? l.correct : Topology().retained(l.keep.key)
        exit(ok ? 0:1)
    }
}
