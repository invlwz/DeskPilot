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
            LinkBar(peer:c.peer,c:c)
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    VStack(alignment:.leading,spacing:5) {
                        Text("显示器自动切换").font(.system(size:17,weight:.semibold))
                        Text(c.detail).font(.system(size:12)).foregroundStyle(dark ? Color.secondary:Color(hex:0x53697C))
                    }
                    Spacer()
                    Toggle("自动检测",isOn:$c.options.automatic).labelsHidden().help("自动检测共享屏 的 HDMI 信号源")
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
                    Text(c.syncEnabled ? c.oinkStatus : (c.options.oinkEnabled ? "请检查设置" : "已关闭"))
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    Toggle("同步 Oink 布局", isOn: $c.options.oinkEnabled).labelsHidden()
                        .help("请先在设置中填写两个布局名称")
                }
                HStack {
                    Text("检测间隔")
                    Picker("检测间隔",selection:$c.options.interval){
                        ForEach(1...5,id:\.self){Text("\($0) 秒").tag($0)}
                    }.labelsHidden().frame(width:77)
                    Spacer()
                    Text("连续确认")
                    Picker("连续确认",selection:$c.options.threshold){
                        ForEach(3...8,id:\.self){Text("\($0) 次").tag($0)}
                    }.labelsHidden().frame(width:77)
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
            HStack(spacing:10) {
                Text("关闭面板后仍在菜单栏运行").font(.system(size:12)).foregroundStyle(.secondary)
                Spacer()
                Button(c.options.paused ? "继续检测":"暂停检测") { c.fault=""; c.options.paused.toggle() }.disabled(c.busy || c.peer.active)
                Button("查看日志"){NSWorkspace.shared.open(logURL)}
                Button("退出"){NSApp.terminate(nil)}
            }.padding(.horizontal,18).padding(.vertical,15)
        }.foregroundStyle(ink).frame(width:474).font(.system(size:13))
         .background(Color(hex:dark ? 0x15212C:0xF1F5F8))
         .toggleStyle(.switch).tint(accent).environment(\.locale,Locale(identifier:"zh_CN"))
    }
}
