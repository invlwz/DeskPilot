import Foundation
import IOKit

func symbol<T>(_ name:String, _ type:T.Type) -> T? {
    guard let p = dlsym(UnsafeMutableRawPointer(bitPattern:-2),name) else { return nil }
    return unsafeBitCast(p,to:T.self)
}
struct Sample {
    let service:String
    let bytes:[UInt8]
    var description:String { service+" "+bytes.map { String(format:"%02X",$0) }.joined(separator:" ") }
}
// IOAVService supplies the 0x51 source byte. Writes require explicit opt-in and a verified display.
final class DDC {
    typealias Open = @convention(c) (CFAllocator?,io_service_t)->Unmanaged<CFTypeRef>?
    typealias Transfer = @convention(c) (CFTypeRef,UInt32,UInt32,UnsafeMutableRawPointer,UInt32)->Int32
    let open = symbol("IOAVServiceCreateWithService", Open.self)
    let read = symbol("IOAVServiceReadI2C", Transfer.self)
    let write = symbol("IOAVServiceWriteI2C", Transfer.self)
    private var verified:String?
    func poll(setInput:UInt8?=nil, preview:DisplayPair?=nil) -> Sample {
        let binding=runtimeDevice
        let target=preview?.shared ?? (binding["shared"] as? String ?? "")
        let expectedVendor=preview?.vendor ?? (binding["vendor"] as? Int ?? 0)
        let expectedModel=preview?.model ?? (binding["model"] as? Int ?? 0)
        var info = "DDC"
        func fail(_ msg:String) -> Sample { Sample(service:info+" "+msg,bytes:[]) }
        guard let open, let read, let write else { return fail("API unavailable") }
        var it:io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("DCPAVServiceProxy"),&it)==0 else { return fail("scan error") }
        defer { IOObjectRelease(it) }
        var external = [io_service_t]()
        defer { for obj in external { IOObjectRelease(obj) } }
        while true {
            let obj = IOIteratorNext(it)
            if obj == 0 { break }
            if IORegistryEntryCreateCFProperty(obj,"Location" as CFString,nil,0)?.takeRetainedValue() as? String == "External" { external.append(obj) }
            else { IOObjectRelease(obj) }
        }
        guard external.count == 1, let proxy = external.first else { verified=nil; return fail("external=\(external.count)") }
        var id:UInt64=0
        guard IORegistryEntryGetRegistryEntryID(proxy,&id)==0, id != 0 else { return fail("no ID") }
        info += String(format:" service=0x%llx",id)
        guard let av=open(nil,proxy)?.takeRetainedValue() else { return fail("open error") }
        let key=target+"-"+String(id)
        guard !target.isEmpty else {return fail("unbound")}
        if verified != key || setInput != nil {
            var e = [UInt8](repeating:0,count:128)
            let rc=read(av,0x50,0,&e,128)
            let vendor=Int(e[8])*256+Int(e[9]), product=Int(e[11])*256+Int(e[10])
            guard rc==0, e.prefix(8).elementsEqual([0,255,255,255,255,255,255,0]),
                  e.reduce(UInt8(0),&+)==0, vendor==expectedVendor,
                  product==expectedModel else {return fail("unverified")}
            verified=key
        }
        if let n=setInput {
            guard preview==nil, targetUUID==target, n>0, binding["direct"] as? Bool == true, Int(n)==binding["other"] as? Int,
                  Topology().extended, unlocked() else {return fail("invalid")}
            var b:[UInt8]=[0x84,3,0x60,0,n]
            b.append(b.reduce(UInt8(0x6e ^ 0x51),^))
            return write(av,0x37,0x51,&b,6)==0 ? Sample(service:info,bytes:[n]):fail("write")
        }
        var request:[UInt8]=[0x82,1,0x60,0xdc]
        let w=write(av,0x37,0x51,&request,4)
        guard w==0 else { return fail("send=\(w)") }
        usleep(65000)
        var b=[UInt8](repeating:0,count:11)
        let r=read(av,0x37,0x51,&b,11)
        guard r==0 else { return fail("read=\(r)") }
        return Sample(service:info+" read=0",bytes:b)
    }
}
