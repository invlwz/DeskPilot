import Foundation
@main struct OinkTest {
    static func main() throws {
        UserDefaults.standard.register(defaults:["pcProfile":"Remote","macProfile":"Local"])
        var input=InputEvidence()
        for s in [Signal.away,.away,.unknown,.here,.away,.away] {
            precondition(input.accept(s,threshold:3)==nil)
        }
        precondition(input.accept(.away, threshold:3) == .windows)
        precondition(input.accept(.here,threshold:3)==nil)
        precondition(input.accept(.here,threshold:3) == .mac)
        var active="w", requests=0, status="applied", duplicate=false, unsafe=false
        func catalog() -> [String:Any] {
            var profiles=[["id":"w","name":["kind":"custom","value":"Remote"]],
                          ["id":"m","name":["kind":"custom","value":"Local"]],
                          ["id":"b","name":["kind":"custom","value":"Other"]]]
            if duplicate {profiles.append(profiles[1])}
            return ["readiness":"ready","token":"qa","profiles":profiles,
                    "active_profile_id":active,"devices":[["disable_hidden_displays":unsafe]]]
        }
        let client=OinkClient { method, params in
            switch method {
            case "layout_profiles":return try JSONSerialization.data(withJSONObject:catalog())
            case "load_layout_profile":
                requests+=1
                precondition(params?["expected_token"]=="qa")
                active=params!["profile_id"]!
                return try JSONSerialization.data(withJSONObject:["operation_id":params!["request_id"]!])
            case "layout_profile_operation":
                return try JSONSerialization.data(withJSONObject:["operation":["id":params!["request_id"]!,"status":status],"state":catalog()])
            default:fatalError()
            }
        }
        _=try client.apply(.windows){true}
        precondition(requests==0)
        do {_=try client.apply(.mac){false};fatalError()}catch OinkError.stale {}
        duplicate=true
        do {_=try client.apply(.mac){true};fatalError()}catch OinkError.missing {}
        duplicate=false;unsafe=true
        do {_=try client.apply(.mac){true};fatalError()}catch OinkError.unsafe {}
        unsafe=false
        precondition(requests==0)
        _=try client.apply(.mac){true}
        precondition(active=="m" && requests==1)
        _=try client.apply(.windows){true}
        precondition(active=="w" && requests==2)
        status="partial"
        do {_=try client.apply(.mac){true};fatalError()}catch OinkError.partial {}
        precondition(requests==3)
        print("PASS isolated Oink mappings, evidence reset, already active, duplicate, unsafe setting, cancellation, verification, partial result")
    }
}
