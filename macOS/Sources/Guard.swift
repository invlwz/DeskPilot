import AppKit

let fm=FileManager.default
func timestamp()->String {
    let fmt=ISO8601DateFormatter()
    fmt.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    return fmt.string(from:Date())
}
func append(_ line:String,to url:URL){
    let data=Data((timestamp()+" "+line+"\n").utf8)
    if !fm.fileExists(atPath:url.path) { fm.createFile(atPath:url.path,contents:nil) }
    if let f=try? FileHandle(forWritingTo:url) {
        defer { try? f.close() }
        _ = try? f.seekToEnd()
        try? f.write(contentsOf:data)
    }
}
struct Ticket:Codable {
    let layout:Layout
    let parent:Int32
    let limit:Double
    let token:String
}
// The guard has its own process and timer. It never sends a DDC request.
final class Rescue {
    let dir:URL
    let child=Process()
    let ticket:Ticket
    var ready:URL {dir.appendingPathComponent(ticket.token+".ready")}
    var file:URL {dir.appendingPathComponent("layout.json")}
    init(_ layout:Layout,_ dir:URL,seconds:Double){
        self.dir=dir
        ticket=Ticket(layout:layout,parent:getpid(),limit:seconds,token:UUID().uuidString)
    }
    func arm()->Bool {
        guard let url=Bundle.main.executableURL,enableDisplay != nil else {return false}
        do {
            try fm.createDirectory(at:dir,withIntermediateDirectories:true)
            try JSONEncoder().encode(ticket).write(to:file,options:.atomic)
            child.executableURL=url
            child.arguments=["--guard",file.path,ticket.token]
            child.standardOutput=FileHandle.nullDevice
            child.standardError=FileHandle.nullDevice
            try child.run()
            for _ in 0..<60 {
                if !child.isRunning {return false}
                if fm.fileExists(atPath:ready.path) {return true}
                usleep(50000)
            }
        } catch {return false}
        return false
    }
    var running:Bool {child.isRunning && fm.fileExists(atPath:ready.path)}
    func beat(){
        try? fm.setAttributes([.modificationDate:Date()],ofItemAtPath:ready.path)
    }
    func finish(){
        try? fm.removeItem(at:ready)
    }
    static func watch(_ file:URL,_ token:String) {
        guard let data=try? Data(contentsOf:file),let t=try? JSONDecoder().decode(Ticket.self,from:data),
              t.token==token, t.parent==getppid(), enableDisplay != nil, t.layout==Layout() else {exit(2)}
        let dir=file.deletingLastPathComponent(), ready=dir.appendingPathComponent(token+".ready")
        let log=dir.appendingPathComponent("rescue.log")
        let start=ProcessInfo.processInfo.systemUptime
        append("READY pid=\(getpid()) parent=\(t.parent) limit=\(t.limit) \(Topology().description)",to:log)
        do {try Data(token.utf8).write(to:ready,options:.atomic)} catch {exit(3)}
        var cause="", missing=0, hiddenSince:Double?, requestedAt:Double?
        while true {
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.25))
            guard let a=try? fm.attributesOfItem(atPath:ready.path), let date=a[.modificationDate] as? Date else {
                append("disarmed",to:log); return
            }
            let now=ProcessInfo.processInfo.systemUptime-start
            let view=Topology()
            if view.active.contains(where:isShared) {hiddenSince=nil;requestedAt=nil}
            else if hiddenSince==nil {hiddenSince=now}
            let hasPad=view.online.contains {id in
                isKeep(id) && uuid(id)==t.layout.keep.key &&
                  (view.active.contains(id) || view.active.contains {helper($0) && CGDisplayMirrorsDisplay(id)==$0})
            }
            missing = hasPad ? 0 : missing+1
            if kill(t.parent,0) != 0 || getppid() != t.parent {cause="parent exited"}
            else if missing>=3 {cause="retained display lost"}
            else if Date().timeIntervalSince(date)>12 {cause="heartbeat lost"}
            else if t.limit>0, let hiddenSince, now-hiddenSince>=t.limit {
                // Let the live parent keep the mirror while HDMI reconnects.
                if let requestedAt {
                    if now-requestedAt>=5 {cause="timeout"}
                } else {
                    requestedAt=now
                    let result=t.layout.reconnect()
                    append("timed recovery enable=\(result)",to:log)
                }
            }
            if !cause.isEmpty {break}
        }
        defer { try? fm.removeItem(at:ready) }
        append("rescue \(cause) \(Topology().description)",to:log)
        if !Topology().active.contains(where:isShared) {
            let sent=t.layout.reconnect()
            append("enable request=\(sent)",to:log)
            if sent {
                for _ in 0..<16 {
                    if Topology().active.contains(where:isShared) {try? fm.removeItem(at:ready);break}
                    RunLoop.current.run(until:Date(timeIntervalSinceNow:0.2))
                }
            }
            let ok=sent && t.layout.restore()
            append("restore=\(ok) \(Topology().description)",to:log)
            if !Topology().active.contains(where:isShared) && !Topology().online.contains(where:isKeep) {
                CGRestorePermanentDisplayConfiguration()
                append("emergency system layout \(Topology().description)",to:log)
            }
        }
    }
}
