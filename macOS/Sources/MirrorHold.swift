import AppKit

// The same watchdog and saved layout travel with the mirror across both
// directions of the switch. A prepared output is not proof of a visible input.
final class MirrorHold {
    let guardProcess: Rescue
    var stable = MirrorStability()
    var confirmed = false
    var observedEpoch: Int?
    var hits = 0
    var pollAfter: TimeInterval = 0
    var syncAfter: Workstation?
    var lostSince: TimeInterval?
    init(_ r: Rescue) { guardProcess = r }
    func begin() {
        confirmed = false
        hits = 0
        stable = MirrorStability()
        syncAfter = nil
    }
}

extension Controller {
    var guardLimit: Double { CommandLine.arguments.contains("--test-guard") ? 120 : 0 }
    var outputReady: Bool {
        let t = Topology()
        if let hold { return hold.guardProcess.running && t.protectedPair }
        return rescue == nil && t.extended
    }

    // When the Mac is already extended, install the follower BEFORE the
    // other computer receives permission to release its HDMI output.
    func prepareTarget() {
        if let hold { hold.begin(); return }
        if rescue != nil { show("联动预备"); return }
        guard let layout = Layout(), sidecar(layout.keep.id) else { return }
        busy = true
        let r = Rescue(layout, support, seconds: guardLimit)
        guard r.arm() else { busy = false; fail("回退保护未就绪"); return }
        hold = MirrorHold(r)
        worker.async { [self] in
            let ok = r.child.isRunning && layout.mirrorSidecar()
            DispatchQueue.main.async { [self] in
                busy = false
                record("联动镜像 ready=\(ok) \(Topology().description)")
                if !ok {
                    hold = nil
                    r.finish()
                    fail("无法保护随航，已取消")
                }
                if quitting { finishForExit() }
            }
        }
    }

    func protectReconnect(_ r: Rescue, reason: String) {
        rescue = nil
        role = .extended
        canShow = false
        let bridge = MirrorHold(r)
        hold = bridge
        status = "正在恢复输出，保留随航镜像"
        worker.async { [self] in
            let ok = r.ticket.layout.reconnectProtected()
            DispatchQueue.main.async { [self] in
                busy = false
                reset(1)
                record("\(reason) protected=\(ok) \(Topology().description)")
                if reason == "自动恢复" { bridge.syncAfter = .mac }
                if !ok { status = "等待共享屏重新连接" }
                if quitting { finishForExit() }
            }
        }
    }

    func observeMirror(_ h: MirrorHold, _ t: Topology, safe: Bool) {
        let r = h.guardProcess
        let now = ProcessInfo.processInfo.systemUptime
        r.beat()
        canHide = safe && t.protectedPair && r.running && !peer.active
        canShow = false
        let usable = t.protectedPair && safe
        if !t.protectedPair {
            if h.lostSince == nil { h.lostSince = now }
        } else { h.lostSince = nil }
        if !r.running || (h.lostSince.map { now - $0 > 6 } ?? false) {
            peer.failCurrent()
            fail("随航保护或显示连接已变化")
            finishMirror(h, emergency: true)
            return
        }
        if !usable || peer.active {
            h.stable = MirrorStability()
            h.hits = 0
            if !usable {
                h.confirmed = false
                status = "保护随航中，等待共享屏重新连接"
            }
            return
        }
        // On cancellation there may still be a Windows picture. Keep the
        // follower until Mac input returns, or reuse it in the next request.
        if !h.confirmed {
            status = "随航保护中，等待 Mac 输入"
            guard calibration.local != 0, now >= h.pollAfter, !reading else {return}
            h.pollAfter = now + 1
            reading = true
            let epoch = generation
            worker.async { [self] in
                let frame = Frame(ddc.poll().bytes)
                DispatchQueue.main.async { [self] in
                    reading = false
                    guard hold === h, !peer.active, !busy, epoch == generation, Topology().protectedPair else {return}
                    if h.observedEpoch != epoch {h.hits = 0}
                    h.observedEpoch = epoch
                    h.hits = calibration.signal(frame) == .here ? h.hits + 1 : 0
                    if h.hits >= 2 {
                        h.confirmed = true
                        record("镜像保护期间已确认 Mac 输入")
                    }
                }
            }
            return
        }
        status = "已切回 Mac，正在确认 HDMI 稳定"
        if h.stable.ready(at:now, epoch:generation, paired:usable, confirmed:h.confirmed, inTransaction:peer.active) {
            finishMirror(h, emergency:false)
        }
    }

    func finishMirror(_ h: MirrorHold, emergency: Bool) {
        guard !busy, hold === h else {return}
        busy = true
        let r = h.guardProcess
        r.beat()
        let layout = r.ticket.layout
        worker.async { [self] in
            if !emergency && !Topology().protectedPair {
                DispatchQueue.main.async { [self] in
                    busy = false
                    h.begin()
                    if quitting {finishForExit()}
                }
                return
            }
            let sent = layout.restore()
            let ok = layout.verifiedInNewProcess(true)
            DispatchQueue.main.async { [self] in
                busy = false
                record("结束随航保护 emergency=\(emergency) restore=\(sent) verified=\(ok) \(Topology().description)")
                if !ok && !Topology().active.contains(where:isShared) && !quitting {
                    // Keep the independent guard armed if the shared output is still absent.
                    hold = nil
                    rescue = r
                    recoveryAttempted = false
                    role = .manualDisabled
                    fail("共享屏未恢复，请检查输入")
                    return
                }
                if companionID() != 0 && Topology().active.contains(where:isShared) {releaseCompanion()}
                r.finish()
                hold = nil
                previous = Topology().description
                reset(3)
                if !ok { fail("未能核实原布局") }
                else {
                    status = "已恢复原扩展布局"
                    mustSeeMac = false
                    if let target = h.syncAfter {scheduleOink(target,delay:1)}
                }
                if quitting {NSApp.reply(toApplicationShouldTerminate:true)}
            }
        }
    }
    func finishForExit() {
        guard !busy else {return}
        if let hold {finishMirror(hold,emergency:true)}
        else if rescue != nil {show("退出恢复")}
        else {NSApp.reply(toApplicationShouldTerminate:true)}
    }
}

extension Controller {
    // Local preflight. Neither physical output is disabled and no VCP value is written.
    func checkMirror() {
        guard let layout=Layout(), sidecar(layout.keep.id), !busy, !peer.active else {
            record("镜像自检未启动，需随航和共享屏同时扩展")
            return
        }
        let r=Rescue(layout,support,seconds:12)
        guard r.arm() else {fail("镜像自检保护未就绪");return}
        busy=true
        worker.async { [self] in
            let mirrored=layout.mirrorSidecar()
            let first=Frame(ddc.poll().bytes)
            usleep(450000)
            let second=Frame(ddc.poll().bytes)
            let ok=mirrored && Topology().protectedPair && r.running
            let before=Topology().description
            let restored=Topology().active.contains(where:isShared) && layout.restore()
            let verified=layout.verifiedInNewProcess(true)
            DispatchQueue.main.async { [self] in
                busy=false
                record("镜像自检 protected=\(ok) input=\(calibration.signal(first).rawValue)/\(calibration.signal(second).rawValue) \(before)")
                record("镜像自检 restore=\(restored) verified=\(verified) \(Topology().description)")
                if verified {r.finish()}
                else {rescue=r}
                if !ok || !verified {fail("镜像自检未通过")}
                else if !quitting {peer.resumeLink()}
                if quitting {finishForExit()}
            }
        }
    }
}
