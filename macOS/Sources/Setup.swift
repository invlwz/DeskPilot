import AppKit
extension Peer {
    func setup(){
        let t=Topology()
        guard !active,c.rescue==nil,c.hold==nil,!c.busy else {return}
        guard t.online.count==2,Set(t.online)==Set(t.active),
              t.online.allSatisfy({CGDisplayIsInMirrorSet($0)==0 && !helper($0)}),
              let d=t.active.first(where:{CGDisplayIsBuiltin($0)==0 && !sidecar($0)}),
              let k=t.active.first(where:{$0 != d}),sidecar(k) || CGDisplayIsBuiltin(k) != 0,
              !uuid(d).isEmpty,!uuid(k).isEmpty,uuid(d) != uuid(k) else {
            c.status="请连接一块外屏，并用内屏或随航扩展显示";return
        }
        let name=NSScreen.screens.first{($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==d}?.localizedName ?? "外接显示器"
        let same=targetUUID==uuid(d)
        let alert=NSAlert()
        alert.messageText="共享屏  ·  "+name
        alert.informativeText="保留"+(sidecar(k) ? "随航 iPad":"内建屏幕")+"。请先让共享屏显示 Mac。输入值为十进制，留空时可手动确认画面。"
        let box=NSView(frame:NSRect(x:0,y:0,width:340,height:288))
        func text(_ title:String,_ at:Int,_ key:String)->NSTextField{
            let label=NSTextField(labelWithString:title);label.frame=NSRect(x:0,y:at,width:130,height:24)
            let value=defaults.string(forKey:key) ?? ""
            let f=NSTextField(string:same && value != "0" ? value:"")
            f.frame=NSRect(x:136,y:at,width:200,height:25);box.addSubview(label);box.addSubview(f);return f
        }
        func toggle(_ title:String,_ at:Int,_ key:String)->NSButton {
            let b=NSButton(checkboxWithTitle:title,target:nil,action:nil)
            b.state=same && defaults.bool(forKey:key) ? .on:.off
            b.frame=NSRect(x:0,y:at,width:340,height:25);box.addSubview(b);return b
        }
        let local=text("本机输入值",252,"local"),other=text("对端输入值",216,"other")
        let preset=toggle("HKC G25H4 专用空帧判定",180,"hkc")
        preset.isEnabled=CGDisplayVendorNumber(d)==0x2163 && CGDisplayModelNumber(d)==0x2521
        let direct=toggle("尝试直接切换输入源（实验性 DDC 写入）",148,"direct")
        let shortcut=toggle("启用全局快捷键  ⌃ ⌥ S",116,"shortcut")
        let mac=text("Oink 本机布局",68,"macProfile"),pc=text("Oink 对端布局",32,"pcProfile")
        alert.accessoryView=box
        alert.addButton(withTitle:"保存")
        alert.addButton(withTitle:"保存并识别本机输入")
        alert.addButton(withTitle:"取消")
        c.busy=true;c.reset(2)
        let result=alert.runModal();c.busy=false
        guard result == .alertFirstButtonReturn || result == .alertSecondButtonReturn,Topology().description==t.description else {return}
        guard let a=UInt8(local.stringValue.isEmpty ? "0":local.stringValue),let b=UInt8(other.stringValue.isEmpty ? "0":other.stringValue),
            a==0 || a != b,direct.state != .on || (a>0 && b>0 && result == .alertFirstButtonReturn),
            mac.stringValue.isEmpty || mac.stringValue != pc.stringValue else {c.status="输入值或布局名无效，请重新设置";return}
        if !same {c.options.automatic=false}
        defaults.set(uuid(d),forKey:"shared");defaults.set(uuid(k),forKey:"keep")
        defaults.set(name+"  ·  保留"+(sidecar(k) ? " iPad":"内建屏幕"),forKey:"displayName")
        defaults.set(Int(CGDisplayVendorNumber(d)),forKey:"vendor")
        defaults.set(Int(CGDisplayModelNumber(d)),forKey:"model")
        defaults.set(preset.isEnabled && preset.state == .on,forKey:"hkc")
        defaults.set(direct.state == .on,forKey:"direct")
        defaults.set(shortcut.state == .on,forKey:"shortcut")
        defaults.set(mac.stringValue,forKey:"macProfile");defaults.set(pc.stringValue,forKey:"pcProfile")
        defaults.set(Int(a),forKey:"local");defaults.set(Int(b),forKey:"other")
        defaults.synchronize()
        c.oinkDone=nil;hotkey();c.reset(2)
        if result == .alertSecondButtonReturn {
            c.busy=true;c.status="正在识别本机输入"
            c.worker.async {
                let first=Frame(self.c.ddc.poll().bytes)
                Thread.sleep(forTimeInterval:0.4)
                let second=Frame(self.c.ddc.poll().bytes)
                DispatchQueue.main.async {
                    self.c.busy=false
                    let note=NSAlert()
                    if case .input(let n)=first,n>0,n<256,n != UInt16(b),first==second,Topology().extended {
                        defaults.set(Int(n),forKey:"local")
                        note.messageText="已识别 Mac 输入值 "+String(n)
                    }else {note.messageText="未能确认输入值，保留原设置";note.informativeText="检查 DDC/CI 开关，或在切换时手动确认画面。"}
                    note.runModal()
                }
            }
        }
    }
}
