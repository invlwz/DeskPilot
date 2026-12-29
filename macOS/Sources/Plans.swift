import Foundation

struct Settings: Codable, Equatable {
    var automatic=false
    var resume=true
    var interval=2
    var threshold=3
    var paused=false
    var syncOink: Bool?
    var oinkEnabled: Bool {
        get { syncOink ?? false }
        set { syncOink = newValue }
    }
}

struct DisplayPair: Codable, Equatable {
    var shared: String
    var keep: String
    var display: String
    var ipad: Bool
    var vendor=0, model=0
    var valid: Bool { !shared.isEmpty && !keep.isEmpty && shared != keep }
    var hkc: Bool { vendor == 0x2163 && model == 0x2521 }
    var keeper: String { ipad ? "随航 iPad" : "内建屏幕" }
    func matches(_ other: Self) -> Bool { shared == other.shared && keep == other.keep }
}

struct DisplayPlan: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var pair: DisplayPair
    var physical = false
    // nil preserves the capabilities of plans saved before the two controls were separated.
    var computerControl: Bool?
    var computer: Bool { computerControl ?? !physical }
    var follows: Bool { physical || settings.automatic }
    mutating func follow(_ on:Bool) {
        let link=computer
        computerControl=link
        physical=on && !link
        settings.automatic=on && !physical
        settings.paused=false
    }
    mutating func useInputDetection() {
        computerControl=computer
        physical=false
        settings.automatic=true
        settings.paused=false
        direct=false
    }
    mutating func enableComputer(_ on:Bool) {
        computerControl=on
        if !on {direct=false;shortcut=false}
    }
    mutating func useDisconnect() {
        computerControl=computer
        physical=true
        settings.automatic=false
        direct=false
    }

    var settings = Settings()
    var local = 0, other = 0
    var nullMeansAway = false, direct = false, shortcut = false
    var mac = "", pc = ""
    var protect = true, continuous = true
    var width = 1920, height = 1080
    var calibrated: Bool { (1...255).contains(local) && (1...255).contains(other) && local != other }
    var canMonitor: Bool { (1...255).contains(local) && (calibrated || (pair.hkc && nullMeansAway)) }
    var layoutsReady: Bool { !mac.isEmpty && !pc.isEmpty && mac != pc }
    var method: String {
        if physical { return "按键跟随 · 断开检测" }
        if settings.automatic {return computer ? "按键跟随 · 输入检测 ＋ 电脑切换":"按键跟随 · 输入检测"}
        return computer ? "电脑切换":"未选择切换方式"
    }
    func copying(to device: DisplayPair, name: String) -> Self {
        var next = self
        next.id = UUID()
        next.name = name
        next.pair = device
        next.local = 0
        next.other = 0
        next.nullMeansAway = false
        next.direct = false
        next.settings.automatic = !physical && !computer
        if !pair.matches(device) {
            next.settings.oinkEnabled=false
            next.mac=""
            next.pc=""
        }
        next.settings.paused = false
        if !device.ipad { next.continuous=false; next.protect=false }
        return next
    }
    func validation(in plans:[Self]) -> String? {
        if !follows && !computer {return "请至少选择一种切换方式。"}
        if physical && computer {return "切走后完全断开时无法从电脑切换。请关闭电脑切换，或在常连屏上选择输入检测。"}
        if !pair.valid { return "请先连接共享屏和保留屏。" }
        if name.isEmpty { return "请填写方案名称。" }
        if plans.contains(where:{$0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame}) {
            return "方案名称已存在，请换一个名称。"
        }
        if settings.oinkEnabled && !layoutsReady { return "请为 Mac 和 Windows 选择两个不同的 Oink 布局。" }
        if physical {
            if pair.ipad && protect && continuous && (!(800...3840).contains(width) || !(600...2160).contains(height)) {
                return "请检查 HiDPI 桌面尺寸。"
            }
        } else {
            if !(0...255).contains(local) || !(0...255).contains(other) { return "输入值应为 1 到 255 的整数，也可以留空。" }
            if local > 0 && local == other { return "本机与对端的输入值不能相同。" }
            if direct && !calibrated { return "直接切源需要两个不同的输入值。" }
            if settings.automatic && !canMonitor { return "自动检测需要识别本机并填写对端输入值。" }
        }
        return nil
    }
}

struct DisplayInventory: Equatable {
    var shared: String?
    var keep: String?
    var ambiguous = false
}

struct PlanCatalog: Codable, Equatable {
    var plans: [DisplayPlan] = []
    var last: UUID?
    var stopped: [DisplayPair]?
    func isStopped(_ pair:DisplayPair) -> Bool {
        stopped?.contains(where:{$0.matches(pair)}) == true
    }
    func successor(of id:UUID) -> DisplayPlan? {
        guard let current=plan(id) else {return nil}
        return plans.first{$0.id != id && $0.pair.matches(current.pair)}
    }
    mutating func stop(_ pair:DisplayPair) {
        if !isStopped(pair) {stopped=(stopped ?? [])+[pair]}
    }
    func plan(_ id: UUID?) -> DisplayPlan? { plans.first { $0.id == id } }
    // Preferred plan comes first within each device pair. Browsing and editing
    // must never change the preference or activate a disconnected monitor.
    mutating func save(_ p:DisplayPlan, use:Bool) {
        if let i=plans.firstIndex(where:{$0.id==p.id}) { plans[i]=p }
        else {plans.append(p)}
        if use { prefer(p.id) }
    }
    mutating func prefer(_ id:UUID) {
        guard let n=plans.firstIndex(where:{$0.id==id}) else {return}
        let selected=plans.remove(at:n)
        plans.insert(selected,at:0)
        stopped?.removeAll{$0.matches(selected.pair)}
        last=id
    }
    mutating func remove(_ id:UUID) {
        plans.removeAll{$0.id==id}
        if last==id {last=nil}
    }
    func match(_ input: DisplayInventory, continuing: UUID?) -> DisplayPlan? {
        guard !input.ambiguous else {return nil}
        if let d=input.shared {
            let list=plans.filter{$0.pair.shared==d}
            if let k=input.keep {
                return list.first{$0.pair.keep==k && !isStopped($0.pair)}
            }
            if stopped?.contains(where:{$0.shared==d}) == true {return nil}
            // A known monitor may bring back a missing Sidecar, only when unambiguous.
            guard Set(list.map{$0.pair.keep}).count==1, let p=list.first,
                  p.physical, p.pair.ipad, p.protect else {return nil}
            return p
        }
        guard let p=plan(continuing),p.physical,!isStopped(p.pair),
              input.keep == p.pair.keep || (input.keep == nil && p.pair.ipad && p.protect) else {return nil}
        return p
    }
    static func migrate(_ d: UserDefaults, settings: Settings) -> Self {
        var book=Self()
        func str(_ k:String)->String { d.string(forKey:k) ?? "" }
        let old=str("displayName")
        let label=old.components(separatedBy:"·").first?.trimmingCharacters(in:.whitespaces) ?? ""
        let work=DisplayPair(shared:str("shared"),keep:str("keep"),display:label.isEmpty ? "外接显示器":label,
                             ipad:old.contains("iPad") || old.contains("随航"),vendor:d.integer(forKey:"vendor"),model:d.integer(forKey:"model"))
        if work.valid {
            var p=DisplayPlan(name:work.hkc ? "工位":work.display,pair:work,settings:settings)
            p.local=d.integer(forKey:"local"); p.other=d.integer(forKey:"other")
            p.nullMeansAway=work.hkc && d.bool(forKey:"hkc")
            p.direct=d.bool(forKey:"direct") && p.calibrated
            p.shortcut=d.bool(forKey:"shortcut")
            p.mac=str("macProfile"); p.pc=str("pcProfile")
            book.plans.append(p)
        }
        let room=DisplayPair(shared:str("physicalDisplay"),keep:str("physicalKeep"),display:"Mi Monitor",ipad:true)
        if room.valid {
            var p=DisplayPlan(name:book.plans.contains(where:{$0.name=="宿舍"}) ? "宿舍 · 按键":"宿舍",pair:room,physical:true)
            p.mac=str("physicalMac"); p.pc=str("physicalWindows")
            p.protect = !d.bool(forKey:"physicalOff")
            p.continuous=d.bool(forKey:"physicalContinuous")
            p.settings.oinkEnabled = !d.bool(forKey:"physicalSyncOff") && p.layoutsReady
            if d.integer(forKey:"physicalWidth")>0 {p.width=d.integer(forKey:"physicalWidth")}
            if d.integer(forKey:"physicalHeight")>0 {p.height=d.integer(forKey:"physicalHeight")}
            book.plans.append(p)
        }
        return book
    }
    static func read(_ url:URL, legacy:UserDefaults, settings:Settings) throws -> Self {
        if FileManager.default.fileExists(atPath:url.path) {
            let book=try JSONDecoder().decode(Self.self,from:Data(contentsOf:url))
            guard Set(book.plans.map(\.id)).count==book.plans.count,book.plans.allSatisfy({$0.pair.valid})
            else {throw CocoaError(.fileReadCorruptFile)}
            return book
        }
        let book=migrate(legacy,settings:settings)
        try book.write(url)
        return book
    }
    func write(_ url:URL) throws {
        try JSONEncoder().encode(self).write(to:url,options:.atomic)
    }
}
