import SwiftUI
import AppKit

final class Delegate:NSObject,NSApplicationDelegate {
    var item:NSStatusItem!
    var controller:Controller!
    var panel:PanelWindow!
    func applicationDidFinishLaunching(_ notification:Notification){
        controller=Controller()
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        let icon=artwork("MenuBarTemplate")
        icon.size=NSSize(width:18,height:18)
        icon.isTemplate=true
        item.button?.image=icon
        item.button?.toolTip="DeskPilot"
        item.button?.target=self
        item.button?.action=#selector(toggle)
        panel=PanelWindow(controller:controller)
        controller.peer.reveal = { [weak self] in
            guard let self, !self.panel.isVisible else {return}
            self.showPanel(fromClick:false)
        }
        record("菜单栏已就绪 登录启动=\(controller.login)")
        if CommandLine.arguments.contains("--check-mirror") {
            controller.checkMirror()
        } else if CommandLine.arguments.contains("--check-guard"),let l=Layout(){
            let check=Rescue(l,support,seconds:3)
            let armed=check.arm()
            record("保护进程自检 ready=\(armed) verify=\(l.verifiedInNewProcess(true))")
            if armed {check.finish()}
        }
    }
    @objc func toggle() {
        if panel.isVisible { panel.dismiss(); return }
        showPanel(fromClick: true)
    }

    private func showPanel(fromClick: Bool) {
        guard let button = item.button, let window = button.window else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let pointer = NSEvent.mouseLocation
        // A status item replicated on several menu bars can report the primary
        // window even when the user clicked its copy on the other display.
        let clicked = fromClick ? NSScreen.screens.first { $0.frame.contains(pointer) } : nil
        guard let screen = clicked ?? window.screen ?? NSScreen.main else { return }
        let x = fromClick && !anchor.insetBy(dx: -2, dy: -2).contains(pointer)
            ? pointer.x : anchor.midX
        controller.updateLogin()
        NSApp.activate(ignoringOtherApps: true)
        panel.present(on: screen, at: x)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        panel?.reposition()
    }

    func applicationDidResignActive(_ notification: Notification) {
        panel?.dismiss()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isVisible { showPanel(fromClick: false) }
        return true
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        controller?.peer.stop()
        guard let c=controller,c.rescue != nil || c.hold != nil else {return .terminateNow}
        c.quitting=true
        c.finishForExit()
        return .terminateLater
    }
}
@main struct Main {
    static func main() throws {
        let a=CommandLine.arguments
        if (a.count==3 || a.count==4) && a[1]=="--fold", let v=ID(a[2]) {
            let keep = a.count==4 ? a[3] : (defaults.string(forKey:"physicalKeep") ?? "")
            exit(PhysicalSwitch.fold(v,keep:keep) ? 0:1)
        }
        if a.count==4 && a[1]=="--guard" {Rescue.watch(URL(fileURLWithPath:a[2]),a[3]);return}
        if a.count==4 && a[1]=="--verify" {Layout.verify(a)}
        try fm.createDirectory(at:support,withIntermediateDirectories:true)
        try fm.createDirectory(at:logURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        let fd=open(support.appendingPathComponent("instance.lock").path,O_CREAT|O_RDWR|O_CLOEXEC,0o600)
        guard fd>=0,flock(fd,LOCK_EX|LOCK_NB)==0 else {return}
        defer {close(fd)}
        signal(SIGPIPE,SIG_IGN)
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate=Delegate()
        app.delegate=delegate
        withExtendedLifetime(delegate){app.run()}
    }
}
