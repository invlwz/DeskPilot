import SwiftUI
import AppKit
import ServiceManagement

extension Color {
    init(hex:Int){
        self.init(.sRGB,red:Double((hex>>16)&255)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255,opacity:1)
    }
}
func artwork(_ name:String)->NSImage {
    if let u=Bundle.main.url(forResource:name,withExtension:"svg"),let image=NSImage(contentsOf:u){return image}
    return NSImage(systemSymbolName:"paperplane.fill",accessibilityDescription:"DeskPilot")!
}
struct Face:ButtonStyle {
    let fill:Color
    let title:Color
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.system(size:13,weight:.medium)).foregroundStyle(title)
          .frame(maxWidth:.infinity,minHeight:35)
          .background(fill,in:RoundedRectangle(cornerRadius:7))
          .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.72:1)
          .contentShape(Rectangle())
    }
}
struct Panel:View {
    @ObservedObject var c:Controller
    @Environment(\.colorScheme) var scheme
    var dark:Bool {scheme == .dark}
    var ink:Color {dark ? .white:Color(hex:0x162D44)}
    let navy=Color(hex:0x18324B)
    var accent:Color {Color(hex:dark ? 0x12B89A:0x00846E)}
    var syncText:String {
        if !c.options.oinkEnabled {return "已关闭"}
        if c.options.paused {return "随检测暂停"}
        if c.plan?.layoutsReady != true {return "请设置布局"}
        if c.peer.active {return "切换完成后同步"}
        if !c.options.automatic && c.oinkStatus=="等待信号确认" {return "联动切换后同步"}
        return c.oinkStatus
    }
    var body: some View {
        VStack(spacing:0){
            HStack(spacing:10) {
                Image(nsImage:artwork("Header")).resizable().frame(width:31,height:32)
                Text("DeskPilot").font(.system(size:23,weight:.semibold))
                Spacer()
                Toggle("登录时启动",isOn:Binding(get:{c.login},set:c.setLogin))
                    .fixedSize().help("在登录这台 Mac 时启动 DeskPilot")
            }.foregroundStyle(.white).padding(.horizontal,22).frame(height:68).background(navy)
            if !c.loginNote.isEmpty {
                Button(c.loginNote){SMAppService.openSystemSettingsLoginItems()}.buttonStyle(.link).padding(.top,10)
            }
            PlanBar(c:c)
            if !c.planError.isEmpty {
                Text(c.planError).foregroundStyle(.orange).padding(.horizontal,20)
            }
            if c.plan==nil {
                VStack(alignment:.leading,spacing:12){
                    Text(c.deviceHint).fixedSize(horizontal:false,vertical:true)
                    if let last=c.catalog.plan(c.catalog.last) {
                        Text("上次使用 · "+last.name+" / "+last.pair.display).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let pair=c.currentPair, c.catalog.isStopped(pair) {
                        Button("选择方案恢复管理"){c.openPlans()}.buttonStyle(Face(fill:navy,title:.white))
                    } else {
                    Button(c.currentPair == nil ? "查看已保存的方案":(c.peer.session.isEmpty ? "添加显示器方案":"绑定共享屏")){
                        c.openPlans(create:c.currentPair != nil)
                    }.buttonStyle(Face(fill:navy,title:.white))
                    }
                }.padding(.horizontal,22).padding(.vertical,12)
                if c.currentPair == nil { Text("连接共享屏和一块内建屏幕或随航 iPad 后即可添加。").font(.caption).foregroundStyle(.secondary) }
                LinkBar(peer:c.peer,c:c)
            } else if c.physicalMode {
                PhysicalPanel(mode:c.physical,c:c)
            } else {
                if c.plan?.computer==true { LinkBar(peer:c.peer,c:c) }
                VStack(alignment:.leading,spacing:12) {
                    HStack {
                        VStack(alignment:.leading,spacing:5) {
                            Text("按键跟随 · 输入检测").font(.system(size:17,weight:.semibold))
                            Text(c.detail).lineLimit(1).truncationMode(.middle).font(.system(size:12)).foregroundStyle(dark ? Color.secondary:Color(hex:0x53697C))
                        }
                        Spacer()
                        if c.plan?.computer==true {Toggle("自动检测",isOn:Binding(get:{c.options.automatic},set:{on in
                            if on && c.plan?.canMonitor != true {c.openPlans(c.selectedID,intent:.monitor);return}
                            c.options.automatic=on
                            if on {c.options.paused=false}
                        })).labelsHidden().help("自动检测共享屏的 HDMI 信号源")}
                    }
                    HStack(spacing:9) {
                        Circle().fill(c.options.paused ? Color.orange:accent).frame(width:8,height:8)
                        Text(c.status).fontWeight(.medium).lineLimit(2)
                        Spacer()
                        if c.busy {ProgressView().controlSize(.small)}
                    }.padding(.horizontal,12).frame(minHeight:39)
                     .foregroundStyle(Color(hex:dark ? 0x87E8D2:0x00634F))
                     .background(Color(hex:dark ? 0x163C38:0xE9F7F3),in:RoundedRectangle(cornerRadius:7))
                    HStack {
                        Text("信号切回时自动恢复扩展")
                        Spacer()
                        Toggle("切回自动恢复",isOn:$c.options.resume).labelsHidden()
                            .help("仅恢复由 DeskPilot 自动停用的共享屏")
                    }.disabled(!c.options.automatic)
                    HStack(spacing: 10) {
                        Text("同步 Oink 布局")
                        Spacer()
                        Text(syncText)
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        Toggle("同步 Oink 布局", isOn:Binding(get:{c.options.oinkEnabled},set:{on in
                            if on && c.plan?.layoutsReady != true {c.openPlans(c.selectedID,intent:.oink);return}
                            c.options.oinkEnabled=on
                        })).labelsHidden()
                            .help("在方案中选择两套 Oink 布局")
                    }
                    HStack(spacing:10) {
                        Button("仅用保留屏"){c.hide(false)}.buttonStyle(Face(fill:Color(hex:dark ? 0x364958:0xEAF0F5),title:ink))
                          .disabled(!c.canHide).help("手动停用后需手动恢复")
                        Button("恢复扩展"){c.show("手动恢复")}.buttonStyle(Face(fill:dark ? Color(hex:0x335B7D):navy,title:.white))
                          .disabled(!c.canShow)
                    }
                }.padding(18).background(dark ? Color(hex:0x212D38):.white,in:RoundedRectangle(cornerRadius:12))
                 .overlay(RoundedRectangle(cornerRadius:12).stroke(Color(hex:dark ? 0x374754:0xDDE6ED),lineWidth:1))
                 .padding(.horizontal,17).padding(.top,14).disabled(c.busy || c.peer.active)
            }
            HStack(spacing:10) {
                Text("关闭面板后仍在菜单栏运行").font(.system(size:12)).foregroundStyle(.secondary)
                Spacer()
                if c.plan != nil && !c.physicalMode {
                    Button(c.options.paused ? "继续检测":"暂停检测") { c.fault=""; c.options.paused.toggle() }.disabled(c.busy || c.peer.active)
                }
                Button("查看日志"){NSWorkspace.shared.open(logURL)}
                Button("退出"){NSApp.terminate(nil)}
            }.padding(.horizontal,18).padding(.vertical,15)
        }.foregroundStyle(ink).frame(width:474).font(.system(size:13))
         .background(Color(hex:dark ? 0x15212C:0xF1F5F8))
         .toggleStyle(.switch).tint(accent).environment(\.locale,Locale(identifier:"zh_CN"))
    }
}

struct PlanBar:View {
    @ObservedObject var c:Controller
    var body:some View {
        HStack(spacing:10){
            Image(systemName:"rectangle.connected.to.line.below")
                .foregroundStyle(.tint).font(.title3)
            Menu {
                ForEach(c.catalog.plans) {p in
                    let usable=c.currentPair?.matches(p.pair)==true
                    Button {
                        if usable && !c.planLocked {
                            if let error=c.savePlan(p,use:true){c.planError=error}
                        } else {c.openPlans(p.id)}
                    } label:{
                        if p.id==c.selectedID {Label(p.name,systemImage:"checkmark")}
                        else {Text(p.name+(usable && !c.planLocked ? "":" · 仅编辑"))}
                    }.disabled(p.id==c.selectedID)
                }
                Divider()
                if let id=c.selectedID {Button("编辑当前方案"){c.openPlans(id)}}
                Button("添加方案"){c.openPlans(create:true)}.disabled(c.currentPair==nil)
                Button("管理方案"){c.openPlans()}
            } label:{
                Text(c.plan?.name ?? (c.currentPair.map{c.catalog.isStopped($0) ? "已停止管理":"未绑定的屏幕"} ?? "未识别显示器"))
                    .font(.headline).lineLimit(1).truncationMode(.middle)
            }.menuStyle(.borderlessButton).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:215,alignment:.leading)
            Spacer()
            Button {c.openPlans()} label:{Label("管理方案",systemImage:"slider.horizontal.3")}
                .buttonStyle(.borderless).fixedSize()
        }.padding(.horizontal,22).frame(height:44)
        Divider()
    }
}
