import SwiftUI
import AppKit

// Use a separate editor so that dismissing a transient menu-bar popover
// during a cable change doesn't discard a partly filled form.
enum PlanIntent {case edit, monitor, oink}

final class PlanWindow: NSObject, NSWindowDelegate {
    private unowned let c:Controller
    private var window:NSWindow?
    init(controller:Controller) { c=controller }
    func present(edit:UUID?, create:Bool,intent:PlanIntent) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let w=NSWindow(contentRect:NSRect(x:0,y:0,width:580,height:574),
                       styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false
        w.title="DeskPilot · 显示器方案"
        w.contentMinSize=NSSize(width:500,height:390)
        w.delegate=self
        window=w
        w.contentView=NSHostingView(rootView:PlanManager(c:c,edit:edit,create:create,intent:intent))
        w.center()
        NSApp.activate(ignoringOtherApps:true)
        w.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        window=nil
    }
}

private struct PlanManager:View {
    @ObservedObject var c:Controller
    @State private var draft:DisplayPlan?
    private struct Deletion {
        let plan:DisplayPlan
        let current:Bool
        let next:DisplayPlan?
        var explanation:String {
            if !current {return "删除「\(plan.name)」不会更改当前方案、Oink 布局或电脑配对。"}
            guard let next else {return "删除「\(plan.name)」后，这组屏幕将停止管理。"}
            return "删除「\(plan.name)」后可启用「\(next.name)」（\(next.method)），也可停止管理这组屏幕。切换方案可能重排桌面。"
        }
    }
    @State private var deleting:Deletion?
    @State private var copiedFrom:DisplayPlan?
    private func remove(_ d:Deletion,stop:Bool) {
        let outcome = !d.current ? "已删除方案" : (stop || d.next==nil ? "已停止管理这组屏幕":"已启用「\(d.next!.name)」")
        message=c.removePlan(d.plan,current:d.current,successor:d.next,stop:stop) ?? outcome
    }
    @State private var message=""
    @State private var firstEdit:UUID?
    @State private var firstCreate:Bool
    let intent:PlanIntent
    init(c:Controller,edit:UUID?,create:Bool,intent:PlanIntent) {
        self.intent=intent
        self.c=c
        _firstEdit=State(initialValue:edit)
        _firstCreate=State(initialValue:create)
    }
    func add(copy:DisplayPlan?=nil) {
        guard let pair=c.currentPair else {message=c.deviceHint;return}
        let base=copy.map{$0.name+" 副本"} ?? pair.display
        var name=base, n=2
        while c.catalog.plans.contains(where:{$0.name==name}) {name="\(base) \(n)";n+=1}
        copiedFrom=copy.flatMap{$0.pair.matches(pair) ? nil:$0}
        draft=copy?.copying(to:pair,name:name) ?? DisplayPlan(name:name,pair:pair,computerControl:false)
        message=""
    }
    var body:some View {
        Group {
            if let draft {
                PlanEditor(c:c,initial:draft,source:copiedFrom) { success in
                    copiedFrom=nil
                    self.draft=nil
                    message=success
                }.id(draft.id)
            } else {
                VStack(spacing:0) {
                    HStack {
                        VStack(alignment:.leading,spacing:5) {
                            Text("显示器方案").font(.title2.bold())
                            Text(c.currentPair.map{"当前接线 · \($0.display) ＋ \($0.keeper)"} ?? c.deviceHint)
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                        Spacer()
                        Button {add()} label:{Label("添加方案",systemImage:"plus")}
                            .buttonStyle(.borderedProminent).disabled(c.currentPair==nil || c.storageLocked)
                    }.padding(20)
                    Divider()
                    ScrollView {
                        VStack(alignment:.leading,spacing:12) {
                            if c.catalog.plans.isEmpty {
                                Label("连接一块外屏和一块保留屏后，点「添加方案」。",systemImage:"display.2")
                                    .frame(maxWidth:.infinity,alignment:.leading).padding()
                            }
                            ForEach(c.catalog.plans) { p in
                                row(p)
                            }
                            Text("接入熟悉的屏幕组合时自动使用上次为它选定的方案。复制会使用当前接线，输入值需要重新确认。")
                                .font(.callout).foregroundStyle(.secondary)
                        }.padding(20)
                    }
                    if !message.isEmpty || !c.planError.isEmpty {
                        Text(c.planError.isEmpty ? message:c.planError).padding(12)
                    }
                }
            }
        }
        .tint(Color(hex:0x00846E))
        .environment(\.locale,Locale(identifier:"zh_CN"))
        .onAppear {
            if let id=firstEdit, var p=c.catalog.plan(id) {
                firstEdit=nil
                if intent == .monitor {p.useInputDetection()}
                if intent == .oink {p.settings.oinkEnabled=true}
                draft=p
            }
            if firstCreate {firstCreate=false;add()}
        }
        .alert("删除此方案？",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting=nil}}),presenting:deleting) { d in
            Button("取消",role:.cancel){}
            if d.current && d.next != nil {
                Button("删除并停止管理",role:.destructive){remove(d,stop:true)}
                Button("删除并启用下一方案",role:.destructive){remove(d,stop:false)}
            } else {
                Button("删除",role:.destructive){remove(d,stop:false)}
            }
        } message:{ d in Text(d.explanation) }
    }
    private func row(_ p:DisplayPlan)->some View {
        let selected=c.selectedID==p.id
        let matches=c.currentPair?.matches(p.pair)==true
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Image(systemName:p.physical ? "display":"desktopcomputer")
                Text(p.name).font(.headline).lineLimit(1).help(p.name)
                Spacer()
                if selected {Label("使用中",systemImage:"checkmark.circle.fill").foregroundStyle(.tint)}
                else if matches {
                    Button("使用此方案"){message=c.savePlan(p,use:true) ?? "已启用「\(p.name)」"}.disabled(c.planLocked)
                } else {Text("未连接").foregroundStyle(.secondary)}
            }
            Text("\(p.pair.display) ＋ \(p.pair.keeper)　·　\(p.method)").foregroundStyle(.secondary)
            if selected && p.physical {
                TrialView(mode:c.physical) {
                    var next=p
                    next.useInputDetection()
                    draft=next
                }.id(p.id)
            }
            HStack {
                Button("编辑"){draft=p;message=""}
                Button("复制到当前接线"){add(copy:p)}.disabled(c.currentPair==nil)
                Spacer()
                Button("删除",role:.destructive){deleting=Deletion(plan:p,current:selected,next:c.catalog.successor(of:p.id))}.disabled(c.planLocked)
            }.controlSize(.small)
        }.padding(16).background(.background,in:RoundedRectangle(cornerRadius:12))
         .overlay(RoundedRectangle(cornerRadius:12).stroke(selected ? Color.accentColor:Color.secondary.opacity(0.24)))
    }
}

private struct PlanEditor:View {
    @ObservedObject var c:Controller
    @State private var draft:DisplayPlan
    @State private var local:String
    @State private var other:String
    @State private var feedback=""
    @State private var scanning=false
    @State private var profiles:[String]=[]
    @State private var oinkNote=""
    @State private var scanNote=""
    @State private var advanced=false
    @State private var original:DisplayPlan?
    let source:DisplayPlan?
    let finish:(String)->Void
    init(c:Controller,initial p:DisplayPlan,source:DisplayPlan?,finish:@escaping (String)->Void) {
        self.c=c;self.finish=finish;self.source=source
        _original=State(initialValue:c.catalog.plan(p.id))
        _draft=State(initialValue:p)
        _local=State(initialValue:p.local>0 ? String(p.local):"")
        _other=State(initialValue:p.other>0 ? String(p.other):"")
        _advanced=State(initialValue:p.direct)
    }
    var existing:Bool {c.catalog.plan(draft.id) != nil}
    var online:Bool {c.currentPair?.matches(draft.pair)==true}
    var useOnSave:Bool {!existing && online}
    var locked:Bool {c.planLocked && (!existing || c.selectedID == draft.id)}
    var body:some View {
        VStack(spacing:0) {
            HStack {
                Text(existing ? "编辑方案":"添加方案").font(.title2.bold())
                Spacer()
                Label(online ? "设备已连接":"离线编辑",systemImage:online ? "checkmark.circle":"display")
                    .foregroundStyle(.secondary)
            }.padding(.horizontal,20).padding(.vertical,14)
            Divider()
            Form {
                Section("屏幕组合") {
                    TextField("方案名称",text:$draft.name,prompt:Text("例如办公室、家里"))
                    LabeledContent("共享屏",value:draft.pair.display)
                    LabeledContent("保留屏",value:draft.pair.keeper)
                }
                Section("你希望怎样切换？") {
                    Toggle("跟随显示器按键",isOn:Binding(get:{draft.follows},set:{draft.follow($0)}))
                    Toggle("从电脑发起切换",isOn:Binding(get:{draft.computer},set:{draft.enableComputer($0)}))
                    if draft.follows {
                        Picker("按键识别方式",selection:Binding(get:{draft.physical},set:{v in
                            if v {draft.useDisconnect()} else {draft.useInputDetection()}
                        })) {
                            Text("断开检测").tag(true)
                            Text("输入检测").tag(false)
                        }.pickerStyle(.segmented)
                        Text(draft.physical ? "切走后外屏会消失。无需配对，按键切回时自动恢复扩展。" :
                             "切走后外屏仍连接。只跟随按键无需配对。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if draft.physical && draft.computer {
                        Text("完全断开的显示器无法从电脑切换。若屏幕保持连接，请选输入检测，否则请关闭电脑切换。").foregroundStyle(.orange)
                    }
                    if draft.physical {physicalOptions}
                    else if draft.follows || draft.computer {linkedOptions}
                    else {Text("可同时启用两项。不确定显示器类型？先选跟随显示器按键，保存后试切。").foregroundStyle(.secondary)}
                }
                Section("Oink 布局") {
                    if let source, source.layoutsReady {
                        Text("已换屏，默认不同步。可填写新布局，或沿用「\(source.name)」的布局。")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("沿用 \(source.mac) / \(source.pc)") {
                            draft.mac=source.mac; draft.pc=source.pc; draft.settings.oinkEnabled=true
                        }
                    }
                    Toggle("切换时同步布局",isOn:$draft.settings.oinkEnabled)
                    if draft.settings.oinkEnabled {
                        layoutField("Mac 显示时",$draft.mac)
                        layoutField("Windows 显示时",$draft.pc)
                        HStack {
                            Button("读取 Oink 布局"){readProfiles()}
                            Text(oinkNote.isEmpty ? "也可以手动填写已保存的布局名称。":oinkNote)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.formStyle(.grouped)
            Divider()
            HStack {
                Text(feedback.isEmpty ? hint:feedback)
                    .font(.callout).foregroundStyle(feedback.isEmpty ? Color.secondary:Color.orange)
                    .fixedSize(horizontal:false,vertical:true)
                Spacer()
                Button("取消"){finish("")}.keyboardShortcut(.cancelAction)
                Button(useOnSave ? "保存并使用":"保存"){save()}
                    .keyboardShortcut(.defaultAction)
                    .disabled((!draft.follows && !draft.computer) || (draft.physical && draft.computer) || scanning || locked || c.storageLocked || (!existing && !online))
            }.padding(16)
        }
    }
    var hint:String {
        if locked {return "切换过程中暂不能保存，请先恢复扩展或等待完成。"}
        if !existing && !online {return "接线已改变，请重新接入这两块屏幕。"}
        if let source {
            let status = !draft.settings.oinkEnabled ? "暂不同步 Oink" :
                (draft.mac==source.mac && draft.pc==source.pc ? "将沿用「\(source.name)」的 Oink 布局":"将同步新设置的 Oink 布局")
            return status + (draft.physical && draft.pair.ipad && draft.protect && draft.continuous ? "。虚拟屏会短暂重排桌面。":"。")
        }
        if !existing {return draft.physical && draft.pair.ipad && draft.protect && draft.continuous ?
            "启用虚拟屏会短暂重排桌面。原有方案会保留。" : "新建独立方案，保留原有方案。"}
        return c.selectedID==draft.id ? "保存后更新当前方案。":"仅更新设置，不切换当前方案。"
    }
    @ViewBuilder var physicalOptions:some View {
        if draft.pair.ipad {
            Toggle("自动恢复随航",isOn:$draft.protect)
            if draft.protect {
                Toggle("用 HiDPI 虚拟屏保持随航",isOn:$draft.continuous)
                if draft.continuous {
                    Picker("桌面大小",selection:$draft.width) {
                        ForEach(Array(Set([1280,1440,1600,1920,draft.width])).sorted(),id:\.self){w in
                            Text("\(w) × \(w == draft.width ? draft.height:w*9/16)").tag(w)
                        }
                    }.onChange(of:draft.width){_,w in draft.height=w*9/16}
                    Text("按 \(draft.width*2) × \(draft.height*2) 渲染。iPad 放在共享屏下方，切走时承载桌面。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !fm.isExecutableFile(atPath:fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AutoSidecar/auto-sidecar").path) {
                    Text("未找到 AutoSidecar。已有随航可用，断开后需手动重连。").foregroundStyle(.orange)
                }
            }
        }
        Text("不确定切走后 HDMI 是否会断开？保存后可在方案列表中试切。")
            .font(.callout).foregroundStyle(.secondary)
    }
    @ViewBuilder var linkedOptions:some View {
        Text(draft.computer ? "保存后在面板配对。只用电脑切换可留空输入值，切换时手动确认画面。" :
             "请校准输入值。切换仍使用显示器按键。")
            .font(.callout).foregroundStyle(.secondary)
        HStack {
            TextField("Mac 输入值",text:$local,prompt:Text("十进制"))
            Button(scanning ? "识别中…":"识别本机输入"){scan()}
                .disabled(!online || scanning || draft.direct || c.planLocked)
        }
        if draft.direct {Text("请先关闭直接写入再识别输入值。").foregroundStyle(.secondary)}
        if !scanNote.isEmpty {Text(scanNote).font(.callout)}
        TextField("Windows 输入值",text:$other,prompt:Text("填写 Windows 端识别出的本机值"))
        if draft.settings.automatic {
            if draft.settings.paused {Toggle("暂停检测",isOn:$draft.settings.paused)}
            Toggle("信号切回时恢复扩展",isOn:$draft.settings.resume)
            Stepper("每 \(draft.settings.interval) 秒检测",value:$draft.settings.interval,in:1...5)
            Stepper("切走连续确认 \(draft.settings.threshold) 次",value:$draft.settings.threshold,in:3...8)
            if draft.pair.hkc { Toggle("HKC G25H4 空帧判定",isOn:$draft.nullMeansAway) }
        }
        if draft.computer { DisclosureGroup("快捷键和高级选项",isExpanded:$advanced) {
            Toggle("全局快捷键　⌃ ⌥ S",isOn:$draft.shortcut)
            Toggle("尝试直接写入输入源（实验性）",isOn:$draft.direct).disabled(scanning)
            if draft.direct {Text("需两个不同的输入值。请先确认显示器支持 DDC/CI 写入。").foregroundStyle(.secondary)}
        }}
    }
    func layoutField(_ name:String,_ value:Binding<String>)->some View {
        HStack {
            TextField(name,text:value)
            if !profiles.isEmpty {
                Menu("选择") {ForEach(profiles,id:\.self){label in Button(label){value.wrappedValue=label}}}.fixedSize()
            }
        }
    }
    func readProfiles(){
        oinkNote="读取中…"
        c.oinkQueue.async {
            let names=(try? OinkClient().state().profiles.compactMap{$0.name.kind=="custom" ? $0.name.value:nil}) ?? []
            DispatchQueue.main.async {
                profiles=Array(Set(names)).sorted()
                oinkNote=profiles.isEmpty ? "没有读到布局，请启动 Oink 或手动填写。":"请选择两套不同的布局。"
            }
        }
    }
    func scan(){
        guard online, !draft.direct, !c.planLocked, unlocked() else {return}
        guard let pair=c.currentPair else {return}
        scanning=true
        scanNote="请让共享屏保持显示 Mac。"
        c.worker.async {
            let a=Frame(c.ddc.poll(preview:pair).bytes)
            Thread.sleep(forTimeInterval:0.4)
            let b=Frame(c.ddc.poll(preview:pair).bytes)
            DispatchQueue.main.async {
                scanning=false
                if case .input(let n)=a, n>0, n<256, a==b, online, unlocked() {
                    local=String(n)
                    scanNote="读到输入值 \(n)。确认是 Mac 画面后再保存。"
                } else {scanNote="未确认输入值，请检查 DDC/CI。原输入值已保留。"}
            }
        }
    }
    private func save(){
        guard original==c.catalog.plan(draft.id) else {
            feedback="方案已在面板中更改。请取消后重新打开，避免覆盖最新设置。"
            return
        }
        var p=draft
        func clean(_ s:String)->String {s.trimmingCharacters(in:.whitespacesAndNewlines)}
        p.name=clean(p.name);p.mac=clean(p.mac);p.pc=clean(p.pc)
        if !p.physical {
            func parse(_ value:String)->Int? {
                if clean(value).isEmpty {return 0}
                guard let n=Int(clean(value)),(1...255).contains(n) else {return nil}
                return n
            }
            guard let a=parse(local) else {feedback="Mac 输入值应为 1 到 255 的整数，或留空。";return}
            guard let b=parse(other) else {feedback="Windows 输入值应为 1 到 255 的整数，或留空。";return}
            p.local=a;p.other=b
        }
        if let msg=c.savePlan(p,use:useOnSave) {feedback=msg;return}
        finish("「\(p.name)」已保存")
    }
}

private struct TrialView:View {
    @ObservedObject var mode:PhysicalSwitch
    let calibrate:()->Void
    @State private var trial=ButtonTrial.idle
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            switch trial {
            case .idle:
                HStack {
                    Button("引导试切"){trial = .waiting}.disabled(!mode.trialReady)
                    Text(mode.trialReady ? "先确认保留屏有画面。试切时请使用显示器按键。" :
                        (mode.sidecarMode && (!mode.protect || !mode.continuous) ?
                            "试切需要开启随航保护和 HiDPI 虚拟屏。" : "等 Mac 扩展和保留屏稳定后可试切。"))
                }
            case .waiting:
                Text("按显示器按键切到 Windows，等 8 秒，再切回 Mac。若保留屏无画面，立即切回 Mac。")
                Button("已完成往返，未提示断开"){trial.confirmRoundTrip(mac:mode.observedMac)}
                    .disabled(!mode.trialReady)
            case .away:
                Text("已检测到 HDMI 断开。请按显示器按键切回 Mac。")
            case .returned:
                Label("已检测到断开和重新连接，适合按键跟随。请核对两边的窗口。",systemImage:"checkmark.circle")
            case .connected:
                Text("未检测到稳定断开。若切走后仍保持连接，可用输入检测跟随按键，无需配对。")
                Button("继续按键跟随，校准输入值",action:calibrate).disabled(!mode.trialReady)
            }
            if trial != .idle {Button("结束试切"){trial = .idle}.buttonStyle(.link)}
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
            .onChange(of:mode.observedMac){_,value in trial.observe(value)}
    }
}
