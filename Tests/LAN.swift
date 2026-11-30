import Foundation
import Network
@main struct NetworkQA {
    @MainActor static func main() async {
        do {
            let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer {try? FileManager.default.removeItem(at:temp)}
            let a=try LANIdentity.load(in:temp.appendingPathComponent("a"))
            let b=try LANIdentity.load(in:temp.appendingPathComponent("b"))
            let c=try LANIdentity.load(in:temp.appendingPathComponent("c"))
            let port=NWEndpoint.Port(rawValue:28965)!
            let server=LANPeers(a,name:"Host",grants:[],port:port);server.start(browse:false)
            defer {server.stop()}
            let s=Sample(at:Date().timeIntervalSince1970*1000,memoryUsed:4*gib,memoryTotal:8*gib,
                         storageFree:100*gib,storageTotal:200*gib,compressed:0,swap:0,cpu:12,gpu:nil,
                         diskRead:nil,diskWrite:nil,netIn:nil,netOut:nil,pressure:"normal",thermal:"normal")
            let p=ProcessRow(pid:42,name:"fixture",identity:"local-only",ram:gib,cpu:0,actionable:true)
            let hw=Hardware(at:s.at,sys_power:24,chip_power:nil,cpu_power:nil,gpu_power:nil,ram_power:nil,ane_power:nil,
                            cpuTemp:40,gpuTemp:41,fans:[1000,1005],trend:[],recent:[],previous:nil)
            let f=Frame(snapshot:Snapshot(sample:s,processes:[p],machine:"Host",history:[],uptime:60),hardware:hw)
            server.publish(f)
            let e=NWEndpoint.hostPort(host:"127.0.0.1",port:port)
            let query=LANRequest(action:"read",name:"Mini")
            let first=try await LANWire.exchange(query,to:e,pin:a.id,identity:b)
            guard !first.allowed && first.frame==nil else {throw PulseError.stale}
            print("Before grant: found host with no telemetry")
            server.grants=[b.id]
            let ok=try await LANWire.exchange(query,to:e,pin:a.id,identity:b)
            guard ok.allowed,ok.frame?.snapshot.sample.at==f.snapshot.sample.at,ok.frame?.hardware?.fans.count==2,
                  ok.frame?.snapshot.processes.contains(where:{$0.actionable})==false else {throw PulseError.stale}
            print("Authorized TLS peer: live telemetry and two fans")
            let unknown=try await LANWire.exchange(query,to:e,pin:a.id,identity:c)
            guard !unknown.allowed && unknown.frame==nil else {throw PulseError.stale}
            do {_=try await LANWire.exchange(query,to:e,pin:c.id,identity:b);throw NSError(domain:"wrong server pin accepted",code:77)}
            catch let e as NSError where e.code != 77 {print("Different certificate with same client name denied; wrong server pin rejected")}
            server.grants=[]
            let final=try await LANWire.exchange(query,to:e,pin:a.id,identity:b)
            guard !final.allowed && final.frame==nil else {throw PulseError.stale}
            print("Grant revocation verified")
        } catch {print("FAIL",error);exit(1)}
    }
}
