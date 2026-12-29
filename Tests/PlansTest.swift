import Foundation

@main struct PlansTest {
    static func main() throws {
        let defaults = UserDefaults(suiteName:"test.deskpilot.\(UUID())")!
        let url = URL(fileURLWithPath:"build/\(UUID()).json")
        defer {try? FileManager.default.removeItem(at:url)}
        let legacy=Settings(automatic:true,resume:false,interval:4,threshold:5,paused:true,syncOink:true)
        func read() throws -> PlanCatalog {try PlanCatalog.read(url,legacy:defaults,settings:legacy)}
        let fresh=try read()
        precondition(fresh.plans.isEmpty)
        try FileManager.default.removeItem(at:url)
        defaults.register(defaults:[
            "shared":"A","keep":"K","displayName":"HKC G25H4 · 保留 iPad","vendor":0x2163,"model":0x2521,
            "hkc":true,"local":5,"other":6,"shortcut":true,"macProfile":"Office M","pcProfile":"Office W",
            "physicalDisplay":"Mi","physicalKeep":"K","physicalMac":"Room M","physicalWindows":"Room W",
            "physicalContinuous":true,"physicalWidth":1920,"physicalHeight":1080
        ])
        var book=try read()
        let a=book.plans[0], room=book.plans[1]
        precondition(book.plans.count==2 && a.settings==legacy && a.calibrated && a.nullMeansAway && a.shortcut)
        precondition(a.mac=="Office M" && a.pc=="Office W" && a.pair.ipad && !a.physical)
        precondition(room.physical && room.protect && room.continuous && room.width==1920 && room.height==1080)
        precondition(room.settings.oinkEnabled && room.pc=="Room W" && room.validation(in:book.plans)==nil)
        let work=DisplayInventory(shared:"A",keep:"K")
        let dorm=DisplayInventory(shared:"Mi",keep:"K")
        let away=DisplayInventory(keep:"K")
        book.prefer(room.id)
        precondition(book.match(away,continuing:nil)==nil && book.match(away,continuing:a.id)==nil)
        precondition(book.match(dorm,continuing:nil)==room && book.match(away,continuing:room.id)==room)
        precondition(book.match(.init(keep:"wrong"),continuing:room.id)==nil)
        precondition(book.match(.init(shared:"Mi"),continuing:nil)==room)
        precondition(book.match(.init(shared:"Mi",keep:"K",ambiguous:true),continuing:room.id)==nil)
        precondition(book.match(.init(shared:"B",keep:"K"),continuing:room.id)==nil)
        precondition(book.match(.init(shared:"A"),continuing:nil)==nil)
        print("PASS migration, physical hot unplug, cold start, ambiguous and unfamiliar devices")

        let pair=DisplayPair(shared:"B",keep:"builtIn",display:"B",ipad:false)
        var source=a
        source.direct=true
        var b=source.copying(to:pair,name:"Home")
        precondition(b.id != a.id && !b.settings.automatic && !b.direct && !b.nullMeansAway)
        precondition(b.local==0 && b.other==0 && !b.settings.paused && b.validation(in:book.plans)==nil)
        precondition(!b.protect && !b.continuous && book.plans.count==2 && book.plan(a.id)==a)
        b.settings.automatic=true
        precondition(b.validation(in:book.plans) != nil)
        b.local=12;b.other=12
        precondition(b.validation(in:book.plans) != nil)
        b.other=16;b.direct=true
        precondition(b.validation(in:book.plans)==nil)
        b.settings.oinkEnabled=true
        b.mac="Home";b.pc="Home"
        precondition(b.validation(in:book.plans) != nil)
        b.pc="Other"
        b.name=a.name
        precondition(b.validation(in:book.plans) != nil)
        b.name="Home"
        book.save(b,use:true)
        try book.write(url)
        let restored=try read()
        let home=DisplayInventory(shared:"B",keep:"builtIn")
        precondition(restored==book && restored.match(work,continuing:b.id)==a)
        precondition(restored.match(home,continuing:a.id)==b && restored.match(work,continuing:b.id)==a)
        var offline=room
        offline.pc="New W"
        book.save(offline,use:false)
        precondition(book.last==b.id && book.match(home,continuing:b.id)==b && book.match(dorm,continuing:b.id)==offline)
        let alt=b.copying(to:pair,name:"Alternate")
        book.save(alt,use:false)
        precondition(book.match(home,continuing:nil)==b)
        book.prefer(alt.id)
        try book.write(url)
        let reopened=try read()
        precondition(reopened.match(home,continuing:nil)==alt && reopened.match(work,continuing:nil)==a)
        book.remove(alt.id)
        precondition(book.match(home,continuing:nil)==b)
        print("PASS copy, cancel, calibration, independent Oink layouts, offline edit, A-B-A and same-device preferences")
        for p in book.plans {book.remove(p.id)}
        try book.write(url)
        let empty=try read()
        precondition(empty.plans.isEmpty)
        let bad=Data("broken".utf8)
        try bad.write(to:url)
        do { _=try read();fatalError("malformed file accepted") } catch is DecodingError {}
        let intact=try Data(contentsOf:url)
        precondition(intact==bad)
        print("PASS deletion survives restart, unreadable catalog preserved")
    }
}
