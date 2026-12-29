import SwiftUI
import Carbon.HIToolbox

final class Peer:ObservableObject {
    weak var c:Controller!
    var reveal:(()->Void)?
    let dir=support.appendingPathComponent("Link")
    var child:Process?, input:FileHandle?
    @Published var info="局域网联动  ·  未配对"
    @Published var code=""
    @Published var session="" {
        didSet {
            sample=ReadinessSample(received:now)
            remote = .checking
            sentState=""
        }
    }
    private var now:TimeInterval {ProcessInfo.processInfo.systemUptime}
    private var sample=ReadinessSample(received:0)
    private var sentState=""
    private var sentAt=0.0
    @Published private(set) var remote:Readiness = .checking
    @Published private(set) var localState:Readiness = .checking
    @Published var lastFailure=""
    private func readiness() -> Readiness {
        if c.busy || active || recovering || c.quitting {return .busy}
        if !c.blocks.isEmpty || !unlocked() {return .locked}
        guard let plan=c.plan else {return .bind}
        if !plan.computer || c.physicalMode {return .disabled}
        if c.rescue != nil {return retained ? .ready:.extend}
        if c.hold != nil {return c.outputReady ? .ready:.extend}
        return c.canUseLink ? .ready:.extend
    }
    func updateReadiness() {
        guard !session.isEmpty else {return}
        let value=sample.current(at:now)
        if remote != value {remote=value}
        let state=readiness()
        if localState != state {localState=state}
        if sentState != state.rawValue || now-sentAt >= 1 {
            sentState=state.rawValue
            sentAt=now
            send("status "+session+" "+sentState)
        }
    }
    @Published var tx=""
    @Published var confirm=false
    @Published var notice=""
    @Published var pending=false
    private var step=""
    private var accepted=false
    private var noticeID=0
    private func feedback(_ text:String, seconds:Double=25) {
        noticeID+=1
        let id=noticeID
        notice=text
        if text.isEmpty {return}
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds) { [weak self] in
            guard let self,self.noticeID==id else {return}
            self.pending=false
            self.notice=""
        }
    }
    var target=false, released=false, recovering=false
    var active:Bool {!tx.isEmpty}
    var deadline=Date()
    var verification:InputWindow?
    var offered=false
    var key:EventHotKeyRef?
    func attach(_ owner:Controller){
        c=owner
        if !CommandLine.arguments.contains("--check-mirror") {resumeLink()}
        var event=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(),{_,_,ptr in
            guard let ptr else {return noErr}
            let p=Unmanaged<Peer>.fromOpaque(ptr).takeUnretainedValue()
            p.request(p.c.rescue != nil)
            return noErr
        },1,&event,Unmanaged.passUnretained(self).toOpaque(),nil)
        hotkey()
    }
    func resumeLink() {
        if fm.fileExists(atPath:dir.appendingPathComponent("peer").path){start(false)}
    }
    func hotkey(){
        if let key {UnregisterEventHotKey(key); self.key=nil}
        guard c.plan?.shortcut == true, c.plan?.computer == true, !c.physicalMode else {return}
        if RegisterEventHotKey(UInt32(kVK_ANSI_S),UInt32(controlKey|optionKey),
            EventHotKeyID(signature:0x44504c54,id:1),GetApplicationEventTarget(),0,&key) != noErr {
            info="快捷键已被占用"
        }
    }
    func start(_ pair:Bool){
        guard child==nil, let url=Bundle.main.executableURL else {return}
        let p=Process(),output=Pipe(),pipe=Pipe()
        p.executableURL=url.deletingLastPathComponent().appendingPathComponent("DeskPilotLink")
        p.arguments=[dir.path]+(pair ? ["pair"]:[])
        p.standardOutput=output;p.standardInput=pipe;p.standardError=FileHandle.nullDevice
        do {try p.run()} catch {info="无法启动联动程序";return}
        child=p;input=pipe.fileHandleForWriting
        DispatchQueue.global().async {
            var pending=Data()
            while true {
                let data=output.fileHandleForReading.availableData
                if data.isEmpty {break}
                pending.append(data)
                while let cut=pending.firstIndex(of:10){
                    let line=String(decoding:pending[..<cut],as:UTF8.self)
                    pending.removeSubrange(...cut)
                    DispatchQueue.main.async {if self.child===p {self.receive(line)}}
                }
            }
            DispatchQueue.main.async {if self.child===p {self.stop()}}
        }
    }
    func send(_ s:String){
        do {try input?.write(contentsOf:Data((s+"\n").utf8))} catch {stop()}
    }
    func stop(){
        lastFailure=""
        let old=child;child=nil
        try? input?.close(); input=nil
        if let old,old.isRunning {old.terminate();old.waitUntilExit()}
        abort()
        info="局域网联动  ·  未连接";code="";session=""
    }
    func forget(){
        guard !active else {return}
        let a=NSAlert();a.messageText="解除配对？";a.informativeText="重新配对前，请在另一台电脑上也解除配对。"
        a.addButton(withTitle:"解除");a.addButton(withTitle:"取消")
        if a.runModal() == .alertFirstButtonReturn && !active {
            stop();try? fm.removeItem(at:dir.appendingPathComponent("peer"))
        }
    }
    func request(_ local:Bool){
        guard !c.physicalMode else {feedback("请使用显示器的信号源按键");return}
        guard !pending,!active else {return}
        guard c.canUseLink else {feedback("请先绑定共享屏并确认扩展显示");return}
        guard !session.isEmpty else {feedback("对端离线，请检查连接");return}
        guard !c.busy,!recovering,unlocked(),c.blocks.isEmpty else {feedback("请等待本机解锁或完成当前操作");return}
        updateReadiness()
        guard remote.permitsRequest,localState == .ready,!session.isEmpty else {feedback(remote.message);return}
        lastFailure=""
        pending=true
        feedback("请求已发出，等待响应")
        let id=noticeID
        record("联动请求 "+(local ? "本机":"对端"))
        send((local ? "take ":"give ")+session)
        DispatchQueue.main.asyncAfter(deadline:.now()+4) { [weak self] in
            guard let self,self.noticeID==id,self.pending else {return}
            self.pending=false
            self.feedback("未收到响应，请检查两端连接")
        }
    }
    func abort(){
        if pending {pending=false;feedback("请求中断，请检查两端连接")}
        guard active else {return}
        if step=="prepare" {
            lastFailure=accepted ? "上次未完成，请在对端绑定共享屏并开启扩展":"上次未完成，请检查本机绑定和保留屏"
            feedback(lastFailure)
        } else if step=="release" {
            feedback("输出切换中断，请检查保留屏")
        } else {
            feedback("未确认画面，切换已取消")
        }
        record("联动中断 stage=\(step) localOK=\(accepted)")
        record("联动 \(tx.prefix(6)) 取消 released=\(released)")
        verification=nil
        c.hold?.begin()
        let shouldRestore=released
        tx="";confirm=false;released=false;c.reset(25)
        c.status="未确认画面，已取消切换"
        if shouldRestore {recovering=true;restoreAfterAbort()}
    }
    func restoreAfterAbort(){
        if c.busy {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.2){self.restoreAfterAbort()}
        } else {
            recovering=false
            if c.rescue != nil && !c.quitting {c.show("联动回退")}
        }
    }
    func reply(_ phase:String,_ ok:Bool){
        guard active else {return}
        confirm=false
        verification=nil
        record("联动 \(tx.prefix(6)) reply=\(phase) ok=\(ok)")
        if !ok || !unlocked() || !c.blocks.isEmpty {
            send("fail "+tx);abort();return
        }
        accepted=true
        send("ok "+tx+" "+phase)
    }
    var retained:Bool {
        guard let r=c.rescue,r.child.isRunning,fm.fileExists(atPath:r.ready.path) else {return false}
        return Topology().retained(r.ticket.layout.keep.key)
    }
    func check(_ id:String,_ phase:String,_ extended:Bool){
        guard tx==id else {return}
        if c.busy {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.2){self.check(id,phase,extended)}
        } else {reply(phase,extended ? (target ? targetReady:c.outputReady):retained)}
    }
    func failCurrent() {
        if active {reply("guard",false)}
    }
    var targetReady:Bool {
        let t=Topology()
        if t.online.contains(where:sidecar) {return c.hold != nil && c.outputReady}
        return c.outputReady
    }
    func verify(_ id:String) {
        guard id==tx,let window=verification else {return}
        guard !c.busy, unlocked(), c.blocks.isEmpty else {reply("verify",false);return}
        let now=ProcessInfo.processInfo.systemUptime
        let ready=targetReady
        if !ready {confirm=false}
        if (window.offerConfirmation(now) || c.calibration.local==0) && ready && !confirm {
            confirm=true
            c.status="仍在检测，仅在共享屏显示 Mac 后手动确认"
            if !offered {offered=true;reveal?()}
        }
        if window.expired(now) {
            record("联动 \(id.prefix(6)) 自动检测已到时，等待最终确认")
            return
        }
        let epoch=c.generation
        let poll=ready && c.calibration.local != 0
        c.worker.asyncAfter(deadline:.now()+0.35){
            let sample=poll ? self.c.ddc.poll():Sample(service:"waiting",bytes:[])
            DispatchQueue.main.async { [self] in
                guard id==tx, var next=verification else {return}
                let signal=c.calibration.signal(Frame(sample.bytes))
                let connected=poll && epoch==c.generation && targetReady
                let time=ProcessInfo.processInfo.systemUptime
                let ok=next.sample(signal,at:time,epoch:c.generation,connected:connected)
                verification=next
                record("联动 \(id.prefix(6)) verify ms=\(Int((time-next.start)*1000)) ready=\(connected) input=\(signal.rawValue) hits=\(next.hits)")
                if ok {reply("verify",true)}
                else {verify(id)}
            }
        }
    }
    func manualConfirm() {
        guard confirm, verification != nil, targetReady, !c.busy else {return}
        record("联动 \(tx.prefix(6)) 共享屏人工确认")
        reply("verify",true)
    }
    func receive(_ line:String){
        let a=line.split(separator:" ").map(String.init)
        guard let phase=a.first else {return}
        switch phase {
        case "status" where a.count==3:
            guard !session.isEmpty,a[1]==session,let state=Readiness(rawValue:a[2]) else {return}
            sample=ReadinessSample(state:state,received:now)
            if remote != state {remote=state}
            if state == .ready && !lastFailure.isEmpty && !active {lastFailure="";feedback("")}
            return
        case "searching":code="";info="请在另一台电脑也开始配对";return
        case "offline","unpaired":if !session.isEmpty {record("联动离线")};session="";code="";abort();info="对端离线  ·  本机功能可用";return
        case "code" where a.count==3: code=a[1];info="请核对两台设备  ·  "+code;reveal?();return
        case "online" where a.count==3: record("联动在线 "+a[1]);code="";session=a[2];updateReadiness();info=(a[1]=="windows" ? "Windows":"Mac")+"  ·  已连接";return
        default:break
        }
        guard a.count==3 else {return}
        let id=a[1]
        if phase=="prepare" {
            pending=false
            guard c.canUseLink,!active,!recovering,!c.busy,!c.quitting,unlocked(),c.blocks.isEmpty,!targetUUID.isEmpty else {
                feedback(targetUUID.isEmpty ? "请先绑定共享屏":"本机暂未就绪，请稍后重试")
                record("联动拒绝 prepare busy=\(c.busy) bound=\(!targetUUID.isEmpty)")
                send("fail "+id);return
            }
            feedback("")
            tx=id;target=a[2]=="target";released=false;c.reset(5)
        }
        guard id==tx else {return}
        record("联动 \(id.prefix(6)) \(phase) \(a[2])")
        if ["prepare","release","verify"].contains(phase) {step=phase;accepted=false}
        deadline=Date().addingTimeInterval(21)
        DispatchQueue.main.asyncAfter(deadline:.now()+21.1){
            if self.tx==id && Date()>self.deadline {self.stop();self.start(false)}
        }
        switch phase {
        case "prepare":
            c.status="正在准备目标屏幕"
            if !target {c.status="等待对端准备共享屏"}
            if target {c.prepareTarget()}
            check(id,phase,target || c.rescue==nil)
        case "release":
            guard unlocked(),c.blocks.isEmpty,!c.busy else {reply(phase,false);return}
            if target {reply(phase,targetReady);return}
            if c.rescue != nil {reply(phase,retained);return}
            if c.plan?.direct == true,let n=c.calibration.other,let port=UInt8(exactly:n) {
                let calibration=c.calibration
                c.busy=true
                c.worker.async {
                    let here=calibration.signal(Frame(self.c.ddc.poll().bytes)) == .here
                    let valid=DispatchQueue.main.sync {self.tx==id}
                    let ok=here && valid && self.c.ddc.poll(setInput:port).bytes==[port]
                    DispatchQueue.main.async {self.c.busy=false;if self.tx==id {self.reply(phase,ok)}}
                }
            } else {
                released=true;c.hide(true);check(id,phase,false)
            }
        case "verify":
            if target {
                verification=InputWindow(start:ProcessInfo.processInfo.systemUptime)
                offered=false
                c.status="正在等待共享屏切回 Mac"
                verify(id)
            }
            else {reply(phase,retained || (!released && c.plan?.direct == true && Topology().extended))}
        case "commit":
            lastFailure="";tx="";confirm=false;released=false;c.reset(8)
            c.status=target ? "已切到本机":"已切到对端"
            feedback(c.status,seconds:7)
            if target {c.mustSeeMac=false}
            c.oinkDone=nil
            if target,let h=c.hold {
                h.confirmed=true
                h.syncAfter = .mac
            } else {c.scheduleOink(target ? .mac:.windows,delay:1)}
        case "abort":abort()
        default:break
        }
    }
}

struct LinkBar:View {
    @ObservedObject var peer:Peer
    @ObservedObject var c:Controller
    var body:some View {
        let blocked=peer.active || peer.pending || c.busy || !c.canUseLink || peer.localState != .ready || !peer.remote.permitsRequest
        VStack(spacing:9){
            HStack {
                Image(systemName:"desktopcomputer")
                Text(peer.notice.isEmpty || !peer.code.isEmpty ? peer.info:peer.notice)
                    .lineLimit(1).minimumScaleFactor(0.85).monospacedDigit()
                Spacer()
                if !peer.session.isEmpty {
                    Text(peer.localState == .ready ? "本机已就绪":(peer.active ? "切换中":"等待绑定或扩展")).font(.caption).foregroundStyle(.secondary)
                }
                if peer.child != nil {Button("解除配对"){peer.forget()}.disabled(peer.active)}
            }
            HStack {
                if peer.session.isEmpty {
                    Button(peer.code.isEmpty ? "开始配对":"两边一致，确认配对"){
                        if peer.code.isEmpty {peer.start(true)}
                        else {peer.send("accept "+peer.code);peer.code="";peer.info="等待对端确认"}
                    }.disabled(peer.code.isEmpty && peer.child != nil)
                    if peer.child != nil && peer.code.isEmpty {
                        Text("等待对端上线").font(.caption).foregroundStyle(.secondary)
                    }
                } else if c.plan != nil {
                    Button(peer.confirm ? "已看到本机画面":"切到本机"){
                        if peer.confirm {peer.manualConfirm()}
                        else {peer.request(true)}
                    }.disabled(!peer.confirm && blocked)
                    Button("切到对端"){peer.request(false)}.disabled(blocked)
                }
            }.buttonStyle(Face(fill:Color(hex:0x007C69),title:.white))
            if !peer.session.isEmpty && c.plan != nil {
                Text(peer.active ? "正在与对端确认切换" :
                        (peer.lastFailure.isEmpty || peer.remote != .legacy ? peer.remote.message : peer.lastFailure+"，可重试"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.horizontal,22).padding(.top,14)
    }
}
