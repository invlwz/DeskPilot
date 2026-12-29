import Foundation

enum Workstation: Equatable {
    case windows, mac, named(String)
    var rawValue:String {
        if case .named(let name) = self { return name }
        return UserDefaults.standard.string(forKey:self == .mac ? "macProfile":"pcProfile") ?? ""}
}

// Count source evidence independently from display ownership. Manually hiding
// HKC must never turn a Mac input into a Windows input or trigger re-enabling.
struct InputEvidence {
    private var last = Signal.unknown
    private var count = 0
    mutating func accept(_ signal: Signal, threshold: Int) -> Workstation? {
        if signal == .unknown { self = InputEvidence(); return nil }
        count = signal == last ? min(8, count + 1) : 1
        last = signal
        if signal == .here { return count >= 2 ? .mac : nil }
        return count >= max(3, min(8, threshold)) ? .windows : nil
    }
}

enum OinkError: String, Error {
    case unavailable = "等待 Oink 就绪"
    case busy = "Oink 正在同步"
    case missing = "请检查布局名称"
    case unsafe = "请关闭隐藏屏幕停用功能"
    case stale = "已取消过期请求"
    case partial = "布局仅部分应用"
    case uncertain = "未确认切换，请检查 Oink"
}

struct OinkState: Decodable {
    struct Entry: Decodable {
        struct Name: Decodable { let kind: String; let value: String? }
        let name: Name
        let id: String
    }
    struct Device: Decodable { let disable_hidden_displays: Bool }
    struct Operation: Decodable { let id: String; let status: String }
    let profiles: [Entry]
    let active_profile_id: String?
    let readiness: String
    let token: String
    let operation: Operation?
    let devices: [Device]
    func id(for target: Workstation) throws -> String {
        guard readiness == "ready", !token.isEmpty,
              !["running","outcome_unknown"].contains(operation?.status ?? "") else { throw OinkError.busy }
        let found = profiles.filter { $0.name.kind == "custom" && $0.name.value == target.rawValue }
        guard found.count == 1, let id = found.first?.id, !id.isEmpty else {throw OinkError.missing}
        if active_profile_id != id, devices.contains(where: { $0.disable_hidden_displays }) {
            throw OinkError.unsafe
        }
        return id
    }
}

struct OinkClient {
    typealias Call = (String, [String: String]?) throws -> Data
    var call: Call = OinkClient.invoke
    private static let binary = URL(fileURLWithPath: "/Applications/Oink.app/Contents/MacOS/oink-agent")

    // Use Oink's bundled CLI. It handles local authentication and versioning.
    // Never open the profile database or start Oink's service ourselves.
    private static func invoke(_ method: String, _ args: [String: String]?) throws -> Data {
        let p = Process()
        p.executableURL = binary
        var argv = ["call", method]
        if let args {
            argv.append(String(decoding: try JSONEncoder().encode(args), as: UTF8.self))
        }
        p.arguments = argv
        let output = Pipe()
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        try p.run()
        let deadline = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now()+4, execute: deadline)
        defer { deadline.cancel() }
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw OinkError.unavailable }
        return data
    }

    func state() throws -> OinkState {
        try JSONDecoder().decode(OinkState.self, from: call("layout_profiles",nil))
    }

    // Never reissue a mutation when an acknowledgement is lost.
    func apply(_ target: Workstation, stillValid: () -> Bool) throws -> String {
        let before = try state()
        let id = try before.id(for: target)
        guard stillValid() else {throw OinkError.stale}
        if before.active_profile_id == id { return "已选中" }
        let request = UUID().uuidString.lowercased()
        let params = ["request_id": request, "expected_token": before.token, "profile_id":id]
        struct Response: Decodable {let operation_id:String}
        struct Query: Decodable {let operation: OinkState.Operation; let state: OinkState}
        do {
            let response = try JSONDecoder().decode(Response.self, from: call("load_layout_profile",params))
            guard response.operation_id == request else {throw OinkError.uncertain}
            for _ in 0..<12 {
                Thread.sleep(forTimeInterval: 0.22)
                let query = try JSONDecoder().decode(Query.self, from: call("layout_profile_operation",["request_id":request]))
                guard query.operation.id == request else {throw OinkError.uncertain}
                if query.operation.status == "running" {continue}
                if query.operation.status == "partial" {throw OinkError.partial}
                guard query.operation.status == "applied", query.state.active_profile_id == id,
                      try state().active_profile_id == id else {throw OinkError.uncertain}
                return "已加载并复核"
            }
        } catch OinkError.partial {throw OinkError.partial}
        catch {throw OinkError.uncertain}
        throw OinkError.uncertain
    }
}
