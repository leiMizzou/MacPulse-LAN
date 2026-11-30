import Foundation
import Security

let local = URL(string: "http://127.0.0.1:8765")!
let gib = 1_073_741_824.0
func gibText(_ bytes: Double) -> String { String(format: "%.1f", bytes / gib) }
func percent(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))%" } ?? "—" }

struct Sample: Codable {
    let at, memoryUsed, memoryTotal, storageFree, storageTotal, compressed, swap: Double
    let cpu, gpu, diskRead, diskWrite, netIn, netOut: Double?
    let pressure, thermal: String
    var time: Date { Date(timeIntervalSince1970: at / 1000) }
}
struct ProcessRow: Codable, Identifiable {
    let pid: Int
    let name, identity: String
    let ram, cpu: Double
    let actionable: Bool
    var id: String { "\(pid)/\(identity)" }
}
struct Snapshot: Codable {
    let sample: Sample
    let processes: [ProcessRow]
    let machine: String
    let history: [Sample]?
    let uptime: Double?
}
struct Hardware: Codable {
    struct Point: Codable { let at: Double; let value: Double? }
    struct Entry: Codable {
        struct Top: Codable { let name:String; let pid:Int; let ram:Double }
        let at:Double
        let watts, memoryUsed, cpuTemp, gpuTemp:Double?
        let pressure:String?
        let top:[Top]
    }
    let at:Double
    let sys_power,chip_power,cpu_power,gpu_power,ram_power,ane_power:Double?
    let cpuTemp,gpuTemp:Double?
    let fans:[Int]
    let trend:[Point]
    let recent:[Entry]
    let previous:Entry?
}
struct Prepared: Decodable { let id, name: String; let pid: Int }
enum PulseError: LocalizedError {
    case code, stale, refused(LocalizedMessage)
    var errorDescription: String? {
        switch self {
        case .code: return L("访问码无效，请从 M5 Ultra 重新复制。")
        case .stale: return L("采样已停更")
        case .refused(let text): return L(text)
        }
    }
}
final class API {
    let base: URL
    init(_ base: URL) { self.base = base }
    func call(_ path: String, _ key: String, body: [String: Any]? = nil) async throws -> Data {
        let origin = base.absoluteString
        let url = base.appendingPathComponent("api/" + path).absoluteString
        let payload = try body.map { String(decoding: try JSONSerialization.data(withJSONObject:$0), as:UTF8.self) }
        let (status, data): (Int,Data) = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos:.utility).async {
                var reply = PulseReply()
                defer { pulse_free(&reply) }
                let result = pulse_request(url, origin, key, payload, &reply)
                guard result == 0 else {
                    continuation.resume(throwing: PulseError.refused("连接中断，请检查本机监控服务（\(result)）。")); return
                }
                let data = reply.data.map { Data(bytes:$0,count:reply.count) } ?? Data()
                continuation.resume(returning:(Int(reply.status),data))
            }
        }
        if status == 401 || status == 403 && path == "snapshot" { throw PulseError.code }
        guard (200..<300).contains(status) else {
            let detail = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw PulseError.refused(detail.map(LocalizedMessage.verbatim) ?? "请求未完成（HTTP \(status)）")
        }
        return data
    }
    func snapshot(_ key: String) async throws -> Snapshot {
        let d = try await call("snapshot", key)
        return try JSONDecoder().decode(Snapshot.self, from: d)
    }
    func prepare(_ row: ProcessRow, _ key: String) async throws -> Prepared {
        let d = try await call("process/prepare", key, body: ["pid": row.pid,"identity": row.identity])
        let result = try JSONDecoder().decode(Prepared.self, from: d)
        guard result.pid == row.pid else { throw PulseError.refused("进程身份已变化，请刷新后重试。") }
        return result
    }
    func stop(_ prepared: Prepared, force: Bool, key: String) async throws {
        _ = try await call("process/stop", key, body: ["id": prepared.id, "force": force])
    }
}
enum Access {
    static var hostKey: String? {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var name = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0,
              String(cString: name) == "Apple M5 Ultra" else { return nil }
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MacPulse/access-code")
        return (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

}
struct Alarm {
    let id: String
    let title: LocalizedMessage
    let level: Int
    let delay: TimeInterval
}
struct AlertRules {
    private var since: [String: Date] = [:]
    mutating func evaluate(_ s: Sample, _ rows: [ProcessRow]) -> [Alarm] {
        var candidates = [Alarm]()
        func add(_ id: String, _ title: LocalizedMessage, _ level: Int, _ delay: TimeInterval = 0) {
            candidates.append(Alarm(id: id, title: title, level: level, delay: delay))
        }
        if s.pressure == "critical" { add("mem-critical","内存压力严重",3) }
        if s.pressure == "warning" { add("mem-warning","内存压力偏高",2,12) }
        if s.thermal == "critical" { add("thermal-critical","系统热状态严重",3) }
        if s.thermal == "serious" { add("thermal","系统热状态偏高",2,12) }
        if s.storageTotal > 0 && s.storageFree < min(20*gib, s.storageTotal*0.05) { add("disk","启动盘仅余 \(gibText(s.storageFree)) GiB",2) }
        for row in rows where s.memoryTotal > 0 && row.ram >= s.memoryTotal * 0.25 {
            add("proc-"+row.id,"\(row.name)（\(String(row.pid))）占用 \(gibText(row.ram)) GiB",1,60)
        }
        if (s.cpu ?? 0) >= 95 { add("cpu","CPU 持续满载",1,120) }
        if (s.gpu ?? 0) >= 95 { add("gpu","GPU 持续满载",1,120) }
        let keys = Set(candidates.map(\.id))
        since = since.filter { keys.contains($0.key) }
        for item in candidates where since[item.id] == nil { since[item.id] = s.time }
        return candidates.filter { s.time.timeIntervalSince(since[$0.id]!) >= $0.delay }
            .sorted { $0.level == $1.level ? $0.id < $1.id : $0.level > $1.level }
    }
}
