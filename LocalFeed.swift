import Foundation
import SystemConfiguration

func outputOf(_ executable: String, _ arguments: [String], seconds: Double = 5) -> Data? {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: executable)
    task.arguments = arguments
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    do { try task.run() } catch { return nil }
    let watchdog = DispatchWorkItem { if task.isRunning { task.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: watchdog)
    let result = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    watchdog.cancel()
    return task.terminationStatus == 0 ? result : nil
}

struct Frame: Codable {
    let snapshot: Snapshot
    let hardware: Hardware?
    var readOnly: Frame {
        let s = snapshot
        let rows = s.processes.map { ProcessRow(pid: $0.pid, name: $0.name, identity: String($0.pid),
                                                ram: $0.ram, cpu: $0.cpu, actionable: false) }
        return Frame(snapshot: Snapshot(sample: s.sample, processes: rows, machine: s.machine,
                                        history: s.history, uptime: s.uptime), hardware: hardware)
    }
}
actor LocalFeed {
    nonisolated static let name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? ProcessInfo.processInfo.hostName
    private let key = Access.hostKey
    private var lastCPU: (busy: UInt64, total: UInt64)?
    private var history = [Sample]()
    private var trend = [Hardware.Point]()
    private var journal = [Hardware.Entry]()
    func next() async throws -> Frame {
        if let key, let s = try? await API(local).snapshot(key), abs(s.sample.time.timeIntervalSinceNow) <= 20 {
            let backend = API(URL(string:"http://127.0.0.1:18793")!)
            let hw = try? await JSONDecoder().decode(Hardware.self, from: backend.call("hardware",key))
            return Frame(snapshot: s, hardware: hw)
        }
        var raw = PulseLocal()
        guard pulse_local(&raw) == 1 else { throw PulseError.stale }
        let old = lastCPU
        lastCPU = (raw.busy, raw.total)
        let delta = old.flatMap { raw.total > $0.total && raw.busy >= $0.busy ?
            100 * Double(raw.busy - $0.busy) / Double(raw.total - $0.total) : nil }
        var sensors = [String:Any]()
        #if arch(arm64)
        if let helper = Bundle.main.executableURL?.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Helpers/macmon"),
           let data = outputOf(helper.path, ["pipe","-s","1","-i","550"]),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String:Any] { sensors = json }
        #endif
        func number(_ name: String) -> Double? { (sensors[name] as? Double).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {case .nominal: thermal="normal";case .fair: thermal="fair";case .serious: thermal="serious";case .critical: thermal="critical";@unknown default: thermal="unknown"}
        let disk = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        let now = Date().timeIntervalSince1970 * 1000
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        let s = Sample(at:now, memoryUsed:min(total,max(0,raw.used)), memoryTotal:total,
                       storageFree:(disk?[.systemFreeSize] as? NSNumber)?.doubleValue ?? 0,
                       storageTotal:(disk?[.systemSize] as? NSNumber)?.doubleValue ?? 0, compressed:raw.compressed, swap:raw.swap,
                       cpu:number("cpu_active_ratio").map { 100 * $0 } ?? delta, gpu:number("gpu_active_ratio").map { 100 * $0 },
                       diskRead:nil,diskWrite:nil,netIn:nil,netOut:nil,
                       pressure:[1:"normal",2:"warning",4:"critical"][raw.pressure] ?? "unknown",thermal:thermal)
        history.append(s); history = Array(history.suffix(90))
        let text = outputOf("/bin/ps",["-axo","pid=,rss=,pcpu=,ucomm="]).flatMap { String(data:$0,encoding:.utf8) } ?? ""
        let rows = text.split(separator:"\n").compactMap { line -> ProcessRow? in
            let cols = line.split(maxSplits:3,whereSeparator: { $0.isWhitespace })
            guard cols.count == 4, let pid=Int(cols[0]), let rss=Double(cols[1]), let cpu=Double(cols[2]) else { return nil }
            return ProcessRow(pid:pid,name:String(cols[3]),identity:String(pid),ram:rss*1024,cpu:cpu,actionable:false)
        }.sorted { $0.ram > $1.ram }
        var hw: Hardware?
        if !sensors.isEmpty {
            let watts = number("sys_power").flatMap { $0 > 0 ? $0 : nil }
            let temps = sensors["temp"] as? [String:Double] ?? [:]
            let fans = (sensors["fans"] as? [[String:Any]] ?? []).compactMap { $0["rpm"] as? Int }
            trend.append(Hardware.Point(at:now,value:watts)); trend = Array(trend.suffix(24))
            if now - (journal.last?.at ?? 0) >= 300_000 {
                let top = rows.prefix(5).map {Hardware.Entry.Top(name:$0.name,pid:$0.pid,ram:$0.ram)}
                journal.append(Hardware.Entry(at:now,watts:watts,memoryUsed:s.memoryUsed,cpuTemp:temps["cpu_temp_avg"],
                                              gpuTemp:temps["gpu_temp_avg"],pressure:s.pressure,top:top))
                journal = Array(journal.suffix(8))
            }
            hw=Hardware(at:now,sys_power:watts,chip_power:number("chip_power"),cpu_power:number("cpu_power"),
                        gpu_power:number("gpu_power"),ram_power:number("ram_power"),ane_power:number("ane_power"),
                        cpuTemp:temps["cpu_temp_avg"],gpuTemp:temps["gpu_temp_avg"],fans:fans,trend:trend,recent:journal.reversed(),previous:nil)
        }
        return Frame(snapshot:Snapshot(sample:s,processes:Array(rows.prefix(35)),machine:Self.name,history:history,
                                       uptime:ProcessInfo.processInfo.systemUptime), hardware:hw)
    }
}
