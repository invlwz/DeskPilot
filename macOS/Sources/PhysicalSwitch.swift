import SwiftUI
import AppKit

// A monitor that disconnects HDMI completely needs no DDC write or peer
// transaction. Keep one virtual display alive across hot unplug.
final class PhysicalSwitch: ObservableObject {
    private var monitor="", pad="", macName="", pcName=""
    private var width=1920, height=1080
    private(set) var sidecarMode=true
    private var layoutKey=""
    var changed:(()->Void)?
    private var configuring=false
    @Published var protect=false {didSet{if !configuring {retry();changed?()}}}
    @Published var continuous=false {didSet{if !configuring {retry();changed?()}}}
    @Published var sync=false {didSet{if !configuring {invalidate();changed?()}}}
    func configurePlan(_ p:DisplayPlan?) {
        configuring=true
        trialReady=false
        defer {configuring=false}
        let different = monitor != p?.pair.shared || pad != p?.pair.keep
        if different {
            release()
            saved=[]
            policy=PhysicalPolicy()
            observedMac=nil
            last=""
            if let connecting, connecting.isRunning {connecting.terminate()}
            connecting=nil
        }
        retry()
        guard let p else { monitor="";pad="";return }
        if owned != 0 && (width != p.width || height != p.height) && Topology().online.contains(where:isMonitor) {
            release()
        }
        monitor=p.pair.shared;pad=p.pair.keep
        macName=p.mac;pcName=p.pc
        width=p.width;height=p.height
        layoutKey="physicalLayout."+p.id.uuidString
        sidecarMode=p.pair.ipad
        protect=sidecarMode && p.protect
        continuous=p.continuous
        sync=p.settings.oinkEnabled
        status="正在确认 HDMI 连接"
        profile=sync ? "等待显示器稳定":"已关闭"
    }
    @Published private(set) var status = "正在确认 HDMI 连接"
    @Published private(set) var profile = "等待显示器稳定"
    @Published private(set) var observedMac:Bool?
    @Published private(set) var trialReady=false
    private var policy = PhysicalPolicy()
    private var owned: ID = 0
    private var last: String = ""
    private var updated: Double = 0
    private var epoch = 0
    private var synced = false
    private var pending = false
    private var retrySync: Double = 0
    private var attempts = 0
    private var nextAttempt: Double = 0
    private var connecting: Process?
    private var mirroredAt:Double?
    private var hidpi = false
    private var mirrorFailed = false
    private var saved: [Screen] = []
    private var time: Double { ProcessInfo.processInfo.systemUptime }

    private func isMonitor(_ id: ID) -> Bool { uuid(id) == monitor }
    private func isPad(_ id: ID) -> Bool { uuid(id) == pad && (sidecarMode ? sidecar(id) : CGDisplayIsBuiltin(id) != 0) }
    private func fallback(_ id: ID) -> Bool {
        CGDisplayVendorNumber(id)==0x756e6b6e && CGDisplayModelNumber(id)==0x76697274
    }
    private func foreign(_ t:Topology) -> Bool {
        t.online.contains { $0 != owned && !fallback($0) && !isMonitor($0) && !isPad($0) }
    }
    private func invalidate() {
        epoch += 1
        synced = false
        retrySync = 0
        profile = sync ? "等待显示器稳定" : "已关闭"
    }
    func retry() {
        trialReady=false
        foldTries=0
        attempts = 0
        nextAttempt = time + 0.7
        mirrorFailed = false
        invalidate()
    }
    private func release() {
        guard owned != 0 else {return}
        if companionID() == owned {releaseCompanion()}
        owned = 0
        mirroredAt=nil
        hidpi=false
        record("按键模式 已释放随航镜像")
    }
    private func attach(_ s:Screen, main:Screen?=nil) {
        guard companionID()==0 else {return}
        let w=width,h=height
        if let main, (800...3840).contains(w), (600...2160).contains(h) {
            hidpi=true
            owned=attachHiDPI(Int32(w),Int32(h),main.hz>0 ? main.hz:60)
        } else {
            hidpi=false
            owned=attachCompanion(Int32(s.width),Int32(s.height),Int32(s.pw),Int32(s.ph),s.hz)
        }
        mirroredAt=nil
        record("按键模式 创建虚拟屏 id=\(owned) HiDPI=\(hidpi)")
        if owned==0 {mirrorFailed=true}
    }

    // One mirror group at a time. When HDMI disappears, fold its desktop
    // into the iPad. No physical display is disabled by this path.
    // Use an independent topology snapshot after HDMI removal. The creating
    // process can still see the old display modes for several seconds.
    static func fold(_ v:ID, keep:String) -> Bool {
        let t=Topology()
        guard unlocked(), t.online.count==2, t.online.contains(v),
              CGDisplayVendorNumber(v)==0xf0f1, [0xd501,0xd502].contains(CGDisplayModelNumber(v)),
              let i=t.active.first(where:{sidecar($0) && uuid($0)==keep})
              else {return false}
        if CGDisplayMirrorsDisplay(v)==i {return true}
        return configure { CGConfigureDisplayMirrorOfDisplay($0,v,i) == .success }
    }
    private var folding:Process?
    private var foldTries=0
    private func foldIfNeeded(_ t:Topology, _ i:ID) -> Bool {
        if CGDisplayMirrorsDisplay(owned)==i && t.active == [i] {
            if foldTries>0 {record("按键模式 已确认 iPad 是唯一桌面")}
            foldTries=0
            return true
        }
        guard folding==nil, let exe=Bundle.main.executableURL else {return false}
        if let sent=mirroredAt, time-sent<1.5 {return false}
        if foldTries>=3 {
            status="未收回全部窗口，请点重试"
            return false
        }
        let p=Process()
        p.executableURL=exe
        p.arguments=["--fold",String(owned),pad]
        folding=p
        foldTries+=1
        mirroredAt=time
        record("按键模式 收回虚拟桌面 尝试=\(foldTries)")
        p.terminationHandler={ [weak self] child in
            DispatchQueue.main.async {
                if self?.folding === child {self?.folding=nil}
                record("按键模式 收回请求 ok=\(child.terminationStatus==0)")
            }
        }
        do {try p.run()} catch {folding=nil}
        return false
    }
    private func pair(_ i:ID, monitor d:ID, topology t:Topology) -> Bool {
        guard owned != 0, t.online.contains(owned), t.active.contains(i),
              isPad(i), !foreign(t), unlocked(), hidpi, isMonitor(d), t.active.contains(owned)
              else {return false}
        let m=CGDisplayBounds(owned), side=CGDisplayBounds(i)
        guard m.width>=side.width, side.width>0, m.height>0 else {return false}
        return configure { c in
            CGConfigureDisplayMirrorOfDisplay(c,d,owned) == .success &&
            CGConfigureDisplayOrigin(c,owned,0,0) == .success &&
            CGConfigureDisplayOrigin(c,i,Int32((m.width-side.width)/2),Int32(m.height)) == .success
        }
    }

    private func maintain(_ t:Topology, _ i:ID, _ d:ID?) -> Bool {
        if let d {
            if owned != 0 && (!continuous || !hidpi || CGDisplayMirrorsDisplay(owned)==i) {
                release()
                updated=time
                return false
            }
            if owned==0, let main=Screen(d), let side=Screen(i), CGDisplayIsInMirrorSet(i)==0, CGDisplayIsInMirrorSet(d)==0 {
                if saved != [main,side] {
                    saved=[main,side]
                    if let data=try? JSONEncoder().encode(saved) {defaults.set(data,forKey:layoutKey)}
                }
                if continuous && !mirrorFailed {attach(side,main:main);return false}
            }
        } else if owned==0 && !mirrorFailed, let side=Screen(i) ?? saved.last {
            attach(side)
            return false
        }
        guard owned != 0 else {return true}
        guard let d else {return foldIfNeeded(t,i)}
        let correct=CGDisplayMirrorsDisplay(d)==owned && t.active.contains(owned)
            && CGMainDisplayID()==owned && CGDisplayBounds(i).minY==CGDisplayBounds(owned).height
        if correct {mirroredAt=nil;return true}
        if let sent=mirroredAt {
            if time-sent < 2 {return false}
        } else if pair(i,monitor:d,topology:t) {
            record("按键模式 镜像目标 HiDPI")
            mirroredAt=time
            return false
        }
        record("按键模式 镜像未通过校验，释放虚拟屏")
        mirrorFailed=true
        release()
        return false
    }
    private func connect() {
        guard connecting == nil, attempts < 3, time >= nextAttempt else {return}
        let p=Process()
        p.executableURL=fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AutoSidecar/auto-sidecar")
        p.arguments=["connect"]
        p.standardOutput=FileHandle.nullDevice
        p.standardError=FileHandle.nullDevice
        attempts+=1
        p.terminationHandler={ [weak self] child in
            DispatchQueue.main.async {
                guard let self, self.connecting === child else {return}
                self.connecting=nil
                self.nextAttempt=self.time+Double(self.attempts)*3
                record("按键模式 随航重连结果=\(child.terminationStatus)")
            }
        }
        do {try p.run(); connecting=p; record("按键模式 尝试重连随航 \(attempts)")}
        catch {attempts=3; record("按键模式 AutoSidecar 不可用")}
    }
    private func updateProfile(_ mac: Bool, _ queue: DispatchQueue) {
        guard sync, !synced, !pending, time >= retrySync else {return}
        let name=mac ? macName:pcName
        guard !name.isEmpty, macName != pcName else {profile="请检查布局名";return}
        let ticket=epoch
        pending=true
        profile="正在切换"
        queue.async { [self] in
            let result:Result<String,OinkError>
            do {
                let message=try OinkClient().apply(.named(name)) {
                    DispatchQueue.main.sync {
                        let now=Topology()
                        return self.epoch==ticket && self.sync && self.policy.mac==mac && unlocked()
                            && !now.online.isEmpty && !self.foreign(now)
                            && now.online.contains(where:self.isMonitor)==mac
                    }
                }
                result = .success(message)
            } catch {result = .failure(error as? OinkError ?? .unavailable)}
            DispatchQueue.main.async { [self] in
                pending=false
                guard epoch==ticket else {return}
                switch result {
                case .success(let message):
                    profile=name; synced=true; record("按键模式 Oink \(name) \(message)")
                case .failure(let error):
                    profile=error.rawValue; record("按键模式 Oink \(name) \(profile)")
                    if error == .busy || error == .unavailable || error == .missing {retrySync=time+15}
                    else {synced=true}
                }
            }
        }
    }

    func observe(_ t:Topology, safe:Bool, queue:DispatchQueue) -> Bool {
        guard !monitor.isEmpty, !pad.isEmpty, monitor != pad else {return false}
        guard !t.online.isEmpty else {return policy.armed}
        let d=t.online.first(where:isMonitor)
        let i=t.online.first(where:isPad)
        let was=policy.mac
        let ready=safe && (d.map { (t.active.contains($0) || (owned != 0 && CGDisplayMirrorsDisplay($0)==owned)) && CGDisplayIsAsleep($0)==0 } ?? true)
        policy.observe(present:d != nil,other:foreign(t),safe:ready,now:time)
        if was != policy.mac {
            observedMac=policy.mac
            trialReady=false
            invalidate()
            if let mac=policy.mac {
                record("按键模式 HDMI \(mac ? "已连接":"已断开")")
                retry()
                mirroredAt=nil
            }
        }
        guard policy.armed else {release();saved=[];return false}
        let snapshot=t.description
        if last != snapshot {last=snapshot;updated=time;trialReady=false}
        guard ready else {status="等待唤醒或解锁";return true}
        guard let mac=policy.mac, time-updated>0.45 else {status="正在确认 HDMI 连接";return true}
        if !sidecarMode {
            status=mac ? "Mac 扩展显示":"Windows 使用显示器 · Mac 仅用内建屏幕"
        } else if !protect {
            if d != nil || i == nil {release()}
            status=owned == 0 ? "随航保护已关闭":"切回 Mac 后关闭保护"
        } else if let i, t.active.contains(i) {
            guard maintain(t,i,d) else {
                if !mac && foldTries>=3 {updateProfile(mac,queue)}
                return true
            }
            if mac && !continuous {status="Mac 扩展显示 · 切走后自动恢复随航"}
            else {status=owned == 0 ? "请检查随航镜像" : (mac ? "Mac 扩展显示 · HiDPI · 随航保护中":"Windows 使用显示器 · Mac 仅用 iPad")}
        } else if i == nil {
            if d != nil || attempts>=3 && connecting==nil {release()}
            if saved.isEmpty, let data=defaults.data(forKey:layoutKey) ?? defaults.data(forKey:"physicalLayout"),
               let a=try? JSONDecoder().decode([Screen].self,from:data), a.count==2,
               a[0].key==monitor, a[1].key==pad {saved=a}
            if !mac && owned==0 && !mirrorFailed && attempts<3, let s=saved.last {attach(s);return true}
            if mac || owned != 0 {connect()}
            status=attempts>=3 && connecting==nil ? "请唤醒 iPad 后重试":"正在恢复随航"
        } else {status="等待 iPad 唤醒"}
        let canTry = mac && i.map { t.active.contains($0) && CGDisplayIsAsleep($0)==0 } == true &&
            (!sidecarMode || (protect && continuous && owned != 0 && hidpi && d.map { CGDisplayMirrorsDisplay($0)==owned } == true))
        if trialReady != canTry {trialReady=canTry}
        updateProfile(mac,queue)
        return true
    }
}

struct PhysicalPanel:View {
    @ObservedObject var mode:PhysicalSwitch
    @ObservedObject var c:Controller
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Label("显示器按键切换",systemImage:"display.2").font(.system(size:17,weight:.semibold))
            if let p=c.plan {Text("\(p.pair.display)  ·  保留\(p.pair.keeper)").foregroundStyle(.secondary).lineLimit(1)}
            Text(mode.status).foregroundStyle(Color(hex:0x10B297)).fontWeight(.medium)
            if mode.sidecarMode {
            Toggle("自动恢复 iPad 随航",isOn:$mode.protect)
            Toggle("保持随航不断开",isOn:$mode.continuous)
                .disabled(!mode.protect)
                .help("使用 HiDPI 虚拟屏，在 HDMI 断开时保留随航桌面")
            }
            HStack {
                Text("同步 Oink 布局")
                Spacer()
                Text(mode.profile).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Toggle("同步 Oink 布局",isOn:Binding(get:{mode.sync},set:{on in
                    if on && c.plan?.layoutsReady != true {c.openPlans(c.selectedID, intent:.oink);return}
                    mode.sync=on
                })).labelsHidden()
            }
            HStack {
                Text("使用显示器按键切换 HDMI 信号源").foregroundStyle(.secondary)
                Spacer()
                Button("重试"){mode.retry()}
            }
        }.padding(22)
    }
}
