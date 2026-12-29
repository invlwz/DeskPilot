import AppKit

let planFile = support.appendingPathComponent("plans.json")

extension Controller {
    var planLocked: Bool {
        busy || rescue != nil || hold != nil || peer.active || peer.pending || peer.recovering || quitting
    }
    var canUseLink:Bool {
        plan?.computer == true && !physicalMode && (rescue != nil || hold != nil || Topology().extended)
    }
    @discardableResult func persist(_ next:PlanCatalog) -> Bool {
        guard !storageLocked else {return false}
        do {
            try next.write(planFile)
            catalog=next
            planError=""
            return true
        } catch {
            planError="方案未保存，请检查磁盘空间和文件权限。"
            record("方案写入失败 \(error)")
            return false
        }
    }

    func storePhysicalOptions() {
        guard var p=plan, p.physical else {return}
        if p.pair.ipad {p.protect=physical.protect; p.continuous=physical.continuous}
        p.settings.oinkEnabled=physical.sync
        var book=catalog
        book.save(p,use:false)
        if !persist(book) {physical.configurePlan(plan)}
    }

    // Count only physical and retained screens. Our own HiDPI mirror appears
    // as a third display and can temporarily own the main display ID.
    func refreshDevices(_ t:Topology, force:Bool=false) {
        guard force || !t.online.isEmpty else {return}
        let signature=t.description + " own=\(companionID())"
        guard force || previousInventory != signature else {return}
        previousInventory=signature
        let units=t.online.filter {
            $0 != companionID() && !(CGDisplayVendorNumber($0)==0x756e6b6e && CGDisplayModelNumber($0)==0x76697274)
        }
        let keepers=units.filter{sidecar($0) || CGDisplayIsBuiltin($0) != 0}
        let monitors=units.filter{!keepers.contains($0)}
        let d=monitors.first, k=keepers.first
        let incompatible=units.contains { id in
            CGDisplayIsInMirrorSet(id) != 0 && !(companionID() != 0 &&
                (CGDisplayMirrorsDisplay(id)==companionID() || CGDisplayMirrorsDisplay(companionID())==id))
        }
        inventory=DisplayInventory(shared:d.map(uuid),keep:k.map(uuid),
                                   ambiguous:incompatible || keepers.count>1 || monitors.count>1)
        currentPair=nil
        if inventory.ambiguous {
            deviceHint=incompatible ? "请先将共享屏与保留屏设为扩展显示。" : "请仅连接一块外屏和一块保留屏，再设置方案。"
        } else if let d,let k {
            let name=NSScreen.screens.first{($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==d}?.localizedName
                ?? catalog.plans.first{$0.pair.shared==uuid(d)}?.pair.display ?? "外接显示器"
            let pair=DisplayPair(shared:uuid(d),keep:uuid(k),display:name,ipad:sidecar(k),
                                 vendor:Int(CGDisplayVendorNumber(d)),model:Int(CGDisplayModelNumber(d)))
            if pair.valid {currentPair=pair}
            deviceHint="发现 \(name) · 保留\(pair.keeper)"
        } else if d != nil {
            deviceHint="请连接 iPad 随航或打开内建屏幕，使用扩展显示。"
        } else {
            deviceHint="未识别共享屏。若显示器正在显示 Windows，请先切到 Mac。"
        }
        if let pair=currentPair, catalog.isStopped(pair) {
            deviceHint="这组屏幕已停止管理。在「管理方案」中选择一份方案即可恢复。"
        }
        let match=catalog.match(inventory,continuing:selectedID)
        if force || match?.id != selectedID {activate(match)}
    }

    private func activate(_ p:DisplayPlan?) {
        let previousID=selectedID
        if physicalMode || p?.physical==true {physical.configurePlan(p?.physical==true ? p:nil)}
        switching=true
        selectedID=p?.id
        physicalMode=p?.physical==true
        options=p?.settings ?? Settings()
        switching=false
        // Rollback helpers read a single atomically replaced binding.
        if let p,!p.physical {
            let identity=currentPair.flatMap{p.pair.matches($0) ? $0:nil} ?? p.pair
            let info:[String:Any]=["shared":identity.shared,"keep":identity.keep,"vendor":identity.vendor,
                                   "model":identity.model,"direct":p.direct,"other":p.other]
            defaults.set(info,forKey:"activeDevice")
        } else {defaults.removeObject(forKey:"activeDevice")}
        defaults.synchronize()
        if var info=p,let pair=currentPair,pair.matches(info.pair),info.pair != pair {
            info.pair=pair
            var book=catalog
            book.save(info,use:false)
            persist(book)
        }
        if let id=p?.id, catalog.last != id {
            var book=catalog
            book.last=id
            persist(book)
        }
        if previousID != p?.id {record("显示器方案 \(p?.method ?? "未识别")")}
        if peer.c != nil {peer.hotkey()}
        fault=""; mustSeeMac=false; oinkDone=nil; oinkStatus="等待信号确认"
        status="正在检查显示器"
        reset(3)
    }

    func savePlan(_ draft:DisplayPlan, use:Bool) -> String? {
        // Editing a disconnected plan never changes the live binding or its rollback helper.
        if !use, draft.id != selectedID, let existing=catalog.plan(draft.id) {
            guard existing.pair.matches(draft.pair) else {return "要使用新屏幕，请复制为新方案。"}
            if let problem=draft.validation(in:catalog.plans) {return problem}
            var next=catalog
            next.save(draft,use:false)
            return persist(next) ? nil:planError
        }
        guard !planLocked else {return "请等待切换完成，或先恢复扩展显示。"}
        let topology=Topology()
        guard !topology.online.isEmpty && unlocked() else {return "请等待桌面恢复后再保存。"}
        refreshDevices(topology)
        if let problem=draft.validation(in:catalog.plans) {return problem}
        let existing=catalog.plan(draft.id)
        var draft=draft
        let present=currentPair?.matches(draft.pair)==true
        if let pair=currentPair, present { draft.pair=pair }
        if existing == nil && !present {return "接线已改变，请重新确认共享屏和保留屏。"}
        if use && !present {return "请接入方案对应的两块屏幕后再启用。"}
        if let existing, !existing.pair.matches(draft.pair) {return "要使用新屏幕，请复制为新方案。"}
        let updatingActive=selectedID==draft.id
        if updatingActive && !present, let existing,
           existing.physical != draft.physical || existing.continuous != draft.continuous ||
           existing.protect != draft.protect || existing.width != draft.width || existing.height != draft.height {
            return "请先切回 Mac，再更改当前方案的显示方式。"
        }
        var next=catalog
        next.save(draft,use:use)
        guard persist(next) else {return planError}
        if use || updatingActive {activate(draft)}
        return nil
    }

    func removePlan(_ p:DisplayPlan, current:Bool, successor:DisplayPlan?, stop:Bool) -> String? {
        guard !planLocked else {return "请先结束当前切换。"}
        let t=Topology()
        guard !t.online.isEmpty, unlocked() else {return "请等待桌面恢复。"}
        refreshDevices(t)
        guard catalog.plan(p.id)==p, (selectedID==p.id)==current,
              !current || catalog.successor(of:p.id)==successor else {
            return "方案或接线已改变，请重新确认删除。"
        }
        if current && currentPair?.matches(p.pair) != true {return "请先切回 Mac，再删除正在使用的方案。"}
        var next=catalog
        next.remove(p.id)
        if current && stop {next.stop(p.pair)}
        if current && !stop, let successor {next.prefer(successor.id)}
        guard persist(next) else {return planError}
        if current {refreshDevices(t,force:true)}
        return nil
    }

    func openPlans(_ edit:UUID?=nil, create:Bool=false, intent:PlanIntent = .edit) {
        if manager==nil {manager=PlanWindow(controller:self)}
        manager?.present(edit:edit,create:create,intent:intent)
    }
}
