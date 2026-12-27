import Foundation
@main struct Test {
    struct Fixture:Decodable {
        struct Input:Decodable {let hex:String?, expected:String}
        struct Sequence:Decodable {let start:String, samples:[String], firstActionAtSample:Int?, expected:String}
        let frames:[Input], sequences:[Sequence]
    }
    static func main() throws {
        let fixture=try JSONDecoder().decode(Fixture.self,from:Data(contentsOf:URL(fileURLWithPath:"Tests/fixtures.json")))
        let windows=Calibration(local:6,other:nil,nullMeansAway:true)
        let mac=Calibration(local:5,other:nil,nullMeansAway:true)
        for f in fixture.frames {
            let b=f.hex?.split(separator:" ").compactMap{UInt8($0,radix:16)} ?? []
            precondition(windows.signal(Frame(b)).rawValue==f.expected)
        }
        for s in fixture.sequences {
            var d=Decision(), result:Action?, index:Int?
            for (i,v) in s.samples.enumerated() {
                if let action=d.accept(Signal(rawValue:v)!,Role(rawValue:s.start)!,3) {result=action;index=i+1;break}
            }
            precondition(index==s.firstActionAtSample && (result?.rawValue ?? "none")==s.expected)
        }
        let good:[UInt8]=[0x6e,0x88,2,0,0x60,0,0,14,0,5,0xdf]
        precondition(mac.signal(Frame(good)) == .here && windows.signal(Frame(good)) == .unknown)
        for i in good.indices {
            var bad=good; bad[i] ^= 1
            precondition(mac.signal(Frame(bad)) == .unknown)
        }
        precondition(Frame([0x6e,0x80,0xbe]) == .empty)
        precondition(Calibration(local:5,other:nil,nullMeansAway:false).signal(.empty) == .unknown)
        for n in 3...8 {
            var d=Decision()
            for _ in 1..<n {precondition(d.accept(.away,.extended,n)==nil)}
            precondition(d.accept(.away,.extended,n) == .disableHKC)
            precondition(d.accept(.here,.autoDisabled,n)==nil)
            precondition(d.accept(.here,.manualDisabled,n)==nil)
            precondition(d.accept(.here,.autoDisabled,n)==nil)
            precondition(d.accept(.here,.autoDisabled,n) == .restoreHKC)
        }
        print("PASS windows fixtures: \(fixture.frames.count) frames, \(fixture.sequences.count) sequences; Mac 05, corruption, thresholds, manual override")
    }
}
