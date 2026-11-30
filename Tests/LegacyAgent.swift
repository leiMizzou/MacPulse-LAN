import Foundation

@main struct Verify {
    static func check(_ ok: Bool, _ msg: String) throws {
        if !ok { throw PulseError.refused("验证失败 " + msg) }
    }
    static func main() async throws {
        guard let token = Access.hostKey else { throw PulseError.refused("在 M5 Ultra 上验证") }
        let agent = API(local)
        let d = try await agent.snapshot(token)
        try check(d.sample.memoryTotal > 0 && abs(d.sample.time.timeIntervalSinceNow)<25 && !d.processes.isEmpty, "实时数据")
        do {
            _ = try await agent.snapshot("invalid")
            throw PulseError.refused("无效访问码未被拒绝")
        } catch PulseError.code { }
        print("实时采样、本机入口、访问码校验通过")
        func testSample(_ t: Double, _ pressure: String = "normal",_ cpu:Double=0)->Sample {
            Sample(at:t*1000,memoryUsed:100*gib,memoryTotal:256*gib,storageFree:200*gib,storageTotal:1000*gib,compressed:0,swap:0,
                   cpu:cpu,gpu:0,diskRead:0,diskWrite:0,netIn:0,netOut:0,pressure:pressure,thermal:"normal")
        }
        var rules = AlertRules()
        try check(rules.evaluate(testSample(0,"warning"),[]).isEmpty, "短时内存波动")
        try check(rules.evaluate(testSample(12,"warning"),[]).first?.id=="mem-warning", "持续内存压力")
        try check(rules.evaluate(testSample(13,"critical"),[]).first?.level==3, "严重内存压力")
        try check(rules.evaluate(testSample(14,"normal",99),[]).isEmpty, "CPU 瞬时峰值")
        try check(rules.evaluate(testSample(134,"normal",99),[]).first?.id=="cpu", "持续满载")
        try check(rules.evaluate(testSample(140),[]).isEmpty, "告警恢复")
        print("告警触发、延时和恢复通过")
        if CommandLine.arguments.contains("--process-fixtures") {
            for force in [false,true] {
                let child = Process()
                guard let path = ProcessInfo.processInfo.environment["PULSE_TEST_FIXTURE"] else {
                    throw PulseError.refused("请指定仅供验证的测试进程")
                }
                child.executableURL = URL(fileURLWithPath:path)
                try child.run()
                defer { if child.isRunning { child.terminate() } }
                var row: ProcessRow?
                for _ in 0..<12 {
                    let snap = try await agent.snapshot(token)
                    row = snap.processes.first { $0.pid == child.processIdentifier && $0.actionable }
                    if row != nil { break }
                    if let p = snap.processes.first(where:{$0.pid == child.processIdentifier}) { print("测试进程采样",p.name,p.actionable); break }
                    try await Task.sleep(nanoseconds:1_000_000_000)
                }
                guard let row else { throw PulseError.refused("测试进程未列为可操作") }
                let wrong = ProcessRow(pid:row.pid,name:row.name,identity:"obsolete",ram:0,cpu:0,actionable:true)
                do {
                    _ = try await agent.prepare(wrong,token)
                    throw NSError(domain:"错误进程身份被接受",code:1)
                } catch PulseError.refused { }
                let prep = try await agent.prepare(row,token)
                try await agent.stop(prep,force:force,key:token)
                for _ in 0..<15 where child.isRunning { try await Task.sleep(nanoseconds:100_000_000) }
                try check(!child.isRunning,"测试进程结束")
                try check(child.terminationReason == .uncaughtSignal && child.terminationStatus == (force ? SIGKILL : SIGTERM),"测试进程信号")
                print(force ? "测试进程强制结束通过" : "测试进程请求退出通过")
            }
        }
    }
}
