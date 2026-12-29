import AppKit
import ServiceManagement
import SwiftUI

let support=fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/DeskPilot Preview")
let logURL=fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DeskPilot Preview/DeskPilot.log")
let prefs=support.appendingPathComponent("settings.json")
func record(_ message:String) {
    if let n=(try? fm.attributesOfItem(atPath:logURL.path))?[.size] as? NSNumber,n.intValue>524288 {
        let old=logURL.appendingPathExtension("1")
        try? fm.removeItem(at:old)
        try? fm.moveItem(at:logURL,to:old)
    }
    append(message,to:logURL)
}
final class Controller:ObservableObject {
    @Published var options:Settings {
        didSet {
            if !switching, var p=plan, !p.physical, p.settings != options {
                p.settings=options
                var book=catalog
                book.save(p,use:false)
                if !persist(book) { options=oldValue }
            }
            if oldValue.oinkEnabled != options.oinkEnabled || oldValue.automatic != options.automatic ||
                oldValue.paused != options.paused {
                oinkDone = nil
                oinkStatus = "等待信号确认"
            }
            reset(1)
        }
    }
    @Published var login=SMAppService.mainApp.status == .enabled
    @Published var loginNote=""
    @Published var status="正在识别显示器"
    @Published var detail="请设置共享屏"
    @Published var canHide=false
    @Published var canShow=false
    @Published var busy=false
    @Published var oinkStatus = "等待信号确认"
    let oinkQueue = DispatchQueue(label: "local.deskpilot.oink", qos: .utility)
    var evidence = InputEvidence()
    var oinkPending: Workstation?
    var oinkDone: Workstation?
    var oinkGeneration = 0
    var rescue:Rescue?
    var hold:MirrorHold?
    var role=Role.extended
    var decision=Decision()
    var next=Date(), stable=Date(), lastPoll=Date.distantPast
    var blocks=Set<String>()
    var generation=0, previous="", lastSignal:Signal?
    var reading=false
    let ddc=DDC()
    let peer=Peer()
    let physical=PhysicalSwitch()
    @Published var catalog=PlanCatalog()
    @Published var selectedID:UUID?
    @Published var currentPair:DisplayPair?
    @Published var deviceHint="正在识别显示器"
    @Published var planError=""
    var switching=false
    var storageLocked=false
    var manager:PlanWindow?
    var previousInventory=""
    var inventory=DisplayInventory()
    var plan:DisplayPlan? { catalog.plan(selectedID) }
    @Published var physicalMode=false
    var calibration:Calibration {
        let other=UInt16(clamping:plan?.other ?? 0)
        return Calibration(local:UInt16(clamping:plan?.local ?? 0),other:other==0 ? nil:other,nullMeansAway:plan?.nullMeansAway == true)
    }
    let worker=DispatchQueue(label:"local.deskpilot.display",qos:.userInitiated)
    var timer:Timer?
    var quitting=false
    var fault=""
    var recoveryAttempted=false
    var uncertainSince:Date?
    var mustSeeMac=false
    init(){
        var o=(try? JSONDecoder().decode(Settings.self,from:Data(contentsOf:prefs))) ?? Settings()
        o.interval=max(1,min(5,o.interval));o.threshold=max(3,min(8,o.threshold))
        options=Settings()
        do {catalog=try PlanCatalog.read(planFile,legacy:defaults,settings:o)}
        catch {
            storageLocked=true
            planError="无法读取方案，已保留原文件。请检查日志。"
            record("读取方案失败 \(error)")
        }
        physical.changed = { [weak self] in self?.storePhysicalOptions() }
        refreshDevices(Topology(), force:true)
        record("启动 \(Topology().description) 自动=\(options.automatic)")
        updateLogin()
        let nc=NSWorkspace.shared.notificationCenter
        func watch(_ name:Notification.Name,_ key:String,_ on:Bool,_ center:NotificationCenter){
            center.addObserver(forName:name,object:nil,queue:.main){ [weak self] _ in
                guard let self else {return}
                if on { self.blocks.insert(key) } else {self.blocks.remove(key)}
                self.reset(25)
                record("系统事件 \(name.rawValue)")
            }
        }
        watch(NSWorkspace.willSleepNotification,"sleep",true,nc)
        watch(NSWorkspace.didWakeNotification,"sleep",false,nc)
        watch(NSWorkspace.screensDidSleepNotification,"dark",true,nc)
        watch(NSWorkspace.screensDidWakeNotification,"dark",false,nc)
        watch(NSWorkspace.sessionDidResignActiveNotification,"session",true,nc)
        watch(NSWorkspace.sessionDidBecomeActiveNotification,"session",false,nc)
        watch(.init("com.apple.screenIsLocked"),"lock",true,DistributedNotificationCenter.default())
        watch(.init("com.apple.screenIsUnlocked"),"lock",false,DistributedNotificationCenter.default())
        peer.attach(self)
        reset(4)
        timer=Timer(timeInterval:0.35,repeats:true){[weak self] _ in self?.tick()}
        RunLoop.main.add(timer!,forMode:.common)
    }
    func updateLogin(){
        login=SMAppService.mainApp.status == .enabled
        loginNote=SMAppService.mainApp.status == .requiresApproval ? "请在系统设置中允许登录项" : ""
    }
    func setLogin(_ on:Bool){
        do {
            if on {try SMAppService.mainApp.register()} else {try SMAppService.mainApp.unregister()}
            updateLogin()
            record("登录启动 \(login)")
        } catch {updateLogin(); loginNote="登录项更改失败，请查看日志";record("\(error)")}
    }
    func reset(_ delay:Double){
        generation+=1;decision.reset();lastSignal=nil
        evidence=InputEvidence()
        oinkPending=nil
        oinkGeneration+=1
        stable=Date().addingTimeInterval(delay)
        next=stable
    }
    func tick(){
        peer.updateReadiness()
        if busy {return}
        let t=Topology()
        if t.description != previous {
            record(t.description)
            reset(previous.isEmpty ? 4:6)
            previous=t.description
        }
        let safe=blocks.isEmpty && unlocked()
        if !planLocked && safe {refreshDevices(t)}
        if physicalMode {
            canHide=false; canShow=false
            _=physical.observe(t,safe:safe,queue:oinkQueue)
            return
        }
        canHide=safe && t.extended && rescue==nil
        canShow=safe && rescue != nil
        detail=plan.map{"\($0.pair.display)  ·  保留\($0.pair.keeper)"} ?? deviceHint
        if let hold {observeMirror(hold,t,safe:safe);return}
        if let r=rescue {
            r.beat()
            if t.active.contains(where:isShared) {
                if companionID() != 0 && r.running {
                    show("系统恢复")
                    return
                }
                record("系统已恢复共享屏，解除管理")
                releaseCompanion()
                clear()
                reset(25)
                return
            }
            if !r.child.isRunning || !fm.fileExists(atPath:r.ready.path) {
                if recoveryAttempted {return}
                recoveryAttempted=true
                fail("保护进程已结束")
                show("安全恢复")
                return
            }
            if !t.retained(r.ticket.layout.keep.key) {
                decision.reset()
                status="保留屏连接变化，等待保护程序"
                if uncertainSince==nil {uncertainSince=Date()}
                if !recoveryAttempted,Date().timeIntervalSince(uncertainSince!)>4,!t.active.contains(where:isKeep) {
                    recoveryAttempted=true;fail("保留屏已断开");show("安全恢复")
                }
                return
            }
        }
        uncertainSince=nil
        if peer.active {return}
        if targetUUID.isEmpty {status=deviceHint;return}
        if !fault.isEmpty && options.paused {status=fault;return}
        if !safe {status="等待唤醒或解锁";decision.reset();return}
        if rescue == nil && !t.extended {status=t.online.contains(where:isKeep) ? "等待两块屏幕扩展显示" : "等待连接保留屏";decision.reset();return}
        let manual = role == .manualDisabled || (rescue != nil && !options.resume)
        if manual && !syncEnabled {status="仅用保留屏  ·  等待手动恢复";return}
        if !options.automatic || options.paused {
            status=rescue != nil ? "仅用保留屏  ·  等待手动恢复" : (options.paused ? "已暂停自动检测" : "扩展显示  ·  自动检测已关闭")
            return
        }
        if plan?.canMonitor != true {status="请编辑方案，补齐输入值后再检测";return}
        if Date()<stable { status="正在等待显示器稳定";return }
        guard !reading, Date()>=next else {return}
        reading=true
        let epoch=generation, before=t.description
        let period=role == .extended ? Double(options.interval):0.7
        if Date().timeIntervalSince(lastPoll)>period+2 {decision.reset(); evidence=InputEvidence()}
        lastPoll=Date()
        next=lastPoll.addingTimeInterval(period-0.02)
        worker.async { [self] in
            let sample=ddc.poll()
            DispatchQueue.main.async { [self] in
                reading=false
                let current=Topology()
                guard !busy, generation==epoch, before==current.description, blocks.isEmpty,
                      unlocked(),options.automatic,!options.paused, Date().timeIntervalSince(lastPoll)<1.5,
                      (role == .extended ? current.extended : current.retained(rescue?.ticket.layout.keep.key ?? "")) else {
                    decision.reset(); evidence=InputEvidence(); return
                }
                let sig=calibration.signal(Frame(sample.bytes))
                if lastSignal != sig {record("\(role.rawValue) \(sig.rawValue) "+sample.description);lastSignal=sig}
                observeInput(sig)
                if manual {
                    status="仅用保留屏  ·  等待手动恢复"
                    decision.reset()
                    return
                }
                if role == .extended && mustSeeMac {
                    if sig == .here {mustSeeMac=false}
                    else {decision.reset();status="保持扩展  ·  等待 Mac 信号";return}
                }
                let action=decision.accept(sig,role,options.threshold)
                switch (role,sig) {
                case (.extended,.here):status="扩展显示  ·  Mac 信号正常"
                case (.extended,.away):status="正在确认切走  ·  \(decision.streak)/\(options.threshold)"
                case (_, .unknown):status="读数无效，保持当前布局"
                default:status="仅用保留屏  ·  等待信号切回"
                }
                if let action {
                    record("信号触发 \(action.rawValue) "+sample.description)
                    if action == .disableHKC {hide(true)}
                    else if options.resume {show("自动恢复")}
                }
            }
        }
    }
    func fail(_ message:String){
        fault=message+"，已暂停"
        record(fault)
        options.paused=true
        status=fault
    }
    func clear(){
        rescue?.finish()
        rescue=nil
        role = .extended
        canShow=false
        previous=Topology().description
    }
    func hide(_ auto:Bool){
        if !auto && peer.active {return}
        let existing=hold
        guard !busy,blocks.isEmpty,unlocked(),rescue==nil,let layout=existing?.guardProcess.ticket.layout ?? Layout() else {return}
        if existing != nil && !outputReady {return}
        busy=true
        status="正在将桌面收回 保留屏"
        reset(1)
        let r=existing?.guardProcess ?? Rescue(layout,support,seconds:guardLimit)
        recoveryAttempted=false
        guard existing != nil || r.arm() else {
            busy=false;fail("回退保护未就绪");return
        }
        record("回退就绪 pid=\(r.child.processIdentifier) limit=\(r.ticket.limit)")
        hold=nil
        rescue=r
        role=auto ? .autoDisabled:.manualDisabled
        worker.async { [self] in
            let sent=r.running && layout.disable(reuse:existing != nil)
            usleep(550000)
            let ok=sent && layout.verifiedInNewProcess(false)
            DispatchQueue.main.async { [self] in
                busy=false
                record("\(auto ? "自动":"手动")收回 sent=\(sent) verified=\(ok) \(Topology().description)")
                if ok {
                    previous=Topology().description
                    reset(0.5)
                    status="仅用保留屏"
                    if quitting {show("退出恢复")}
                    else if auto && !peer.active {scheduleOink(.windows, delay: 1.6)}
                } else {
                    fail("收回未通过验证")
                    if let existing, !sent {
                        rescue=nil;role = .extended;hold=existing
                        if quitting {finishForExit()}
                    } else if sent {show("安全恢复")}
                    else {clear();if quitting {NSApp.reply(toApplicationShouldTerminate:true)}}
                }
            }
        }
    }
    func show(_ reason:String){
        if reason=="手动恢复" && peer.active {return}
        guard !busy,let r=rescue else {return}
        busy=true
        reset(1)
        r.beat()
        status="正在恢复扩展显示"
        record(reason+" 开始")
        if !quitting && companionID() != 0 && r.running {
            protectReconnect(r,reason:reason)
            return
        }
        worker.async { [self] in
            let layout=r.ticket.layout
            let sent=layout.restore()
            let ok=layout.verifiedInNewProcess(true)
            DispatchQueue.main.async { [self] in
                busy=false
                record("\(reason) sent=\(sent) verified=\(ok) \(Topology().description)")
                if ok || Topology().active.contains(where:isShared) {
                    releaseCompanion()
                    clear()
                }
                mustSeeMac=true
                if !ok {recoveryAttempted=true;fail("未能核实原布局")}
                else {status="已恢复扩展显示"}
                reset(reason=="手动恢复" ? 30:8)
                if ok && reason == "自动恢复" {scheduleOink(.mac, delay: 1.6)}
                if quitting { NSApp.reply(toApplicationShouldTerminate:true) }
            }
        }
    }
}
