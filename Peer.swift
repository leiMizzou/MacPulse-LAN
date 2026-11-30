import Foundation
import Network
import Security
import CryptoKit

struct MacNode: Identifiable {
    let id, name, short: String
    let endpoint:NWEndpoint
    var allowed:Bool
    var displayName:String {short=="M5" ? "M5 Ultra · "+name : name}
    var mark:String {String(id.prefix(10)).uppercased()}
}
struct LANRequest: Codable {
    let action, name:String
    var ticket:String? = nil
    var report:MenuCheck.Result? = nil
}
struct LANReply: Codable {
    let id, name, short:String
    let allowed:Bool
    var frame:Frame? = nil
}
enum LANWire {
    static let queue=DispatchQueue(label:"local.macpulse.lan.io",qos:.utility)
    static let port=NWEndpoint.Port(rawValue:18796)!
    static let service="_macpulse._tcp"
    static func parameters(_ local:LANIdentity,pin:String?=nil) -> NWParameters {
        let tls=NWProtocolTLS.Options(), o=tls.securityProtocolOptions
        sec_protocol_options_set_local_identity(o,sec_identity_create(local.identity)!)
        sec_protocol_options_set_min_tls_protocol_version(o,.TLSv13)
        sec_protocol_options_set_peer_authentication_required(o,true)
        sec_protocol_options_set_tls_resumption_enabled(o,false)
        sec_protocol_options_set_tls_tickets_enabled(o,false)
        sec_protocol_options_set_verify_block(o,{ _,trust,complete in
            let chain=SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
            guard let cert=chain?.first else {complete(false);return}
            complete(pin.map {LANIdentity.fingerprint(cert)==$0} ?? true)
        },queue)
        let p=NWParameters(tls:tls,tcp:NWProtocolTCP.Options())
        p.acceptLocalOnly=true;p.includePeerToPeer=false
        return p
    }
    static func fingerprint(_ c:NWConnection) throws -> String {
        guard let m=c.metadata(definition:NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else {throw PulseError.refused("未建立局域网加密连接")}
        var id:String?
        sec_protocol_metadata_access_peer_certificate_chain(m.securityProtocolMetadata) {cert in
            if id == nil {id=LANIdentity.fingerprint(sec_certificate_copy_ref(cert).takeRetainedValue())}
        }
        guard let id else {throw PulseError.refused("对方未提供设备证书")};return id
    }
    static func arm(_ c:NWConnection) -> DispatchWorkItem {
        let limit=DispatchWorkItem {c.cancel()}
        queue.asyncAfter(deadline:.now()+6,execute:limit);c.start(queue:queue)
        return limit
    }
    static func send<T:Encodable>(_ value:T,to c:NWConnection) async throws {
        let body=try JSONEncoder().encode(value)
        guard body.count<2_000_000 else {throw PulseError.stale}
        var size=UInt32(body.count).bigEndian
        var bytes=withUnsafeBytes(of:&size){Data($0)};bytes.append(body)
        try await withCheckedThrowingContinuation { (cont:CheckedContinuation<Void,Error>) in
            c.send(content:bytes,completion:.contentProcessed {error in
                if let error {cont.resume(throwing:error)} else {cont.resume()}
            })
        }
    }
    static func read<T:Decodable>(_ type:T.Type,from c:NWConnection,limit:Int) async throws -> T {
        func bytes(_ count:Int) async throws -> Data {
            try await withCheckedThrowingContinuation {cont in
                c.receive(minimumIncompleteLength:count,maximumLength:count) {data,_,_,error in
                    if let data,data.count==count {cont.resume(returning:data)}
                    else {cont.resume(throwing:error as Error? ?? PulseError.refused("局域网连接中断"))}
                }
            }
        }
        let size=try await bytes(4).reduce(0){ ($0<<8)|Int($1) }
        guard size>0,size<=limit else {throw PulseError.refused("数据大小异常")}
        return try await JSONDecoder().decode(type,from:bytes(size))
    }
    static func exchange(_ req:LANRequest,to endpoint:NWEndpoint,pin:String?,identity:LANIdentity) async throws -> LANReply {
        let c=NWConnection(to:endpoint,using:parameters(identity,pin:pin))
        let timer=arm(c);defer {timer.cancel();c.cancel()}
        try await send(req,to:c)
        let reply=try await read(LANReply.self,from:c,limit:2_000_000)
        guard try fingerprint(c)==reply.id else {throw PulseError.refused("设备身份不匹配")}
        return reply
    }
    static func direct(_ ip:String) -> NWEndpoint? {
        // Only direct numeric LAN addresses; loopback also supports local integration tests.
        guard let address=IPv4Address(ip),pulse_lan_address(ip) != 0 else {return nil}
        return .hostPort(host:.ipv4(address),port:port)
    }
    static func address(_ endpoint:NWEndpoint) -> String? {
        guard case .hostPort(let host,_) = endpoint else{return nil}
        switch host {case .ipv4(let ip):return ip.debugDescription.components(separatedBy:"%")[0]
        case .ipv6(let ip):return ip.debugDescription.components(separatedBy:"%")[0].replacingOccurrences(of:"::ffff:",with:"")
        default:return nil}
    }
}

@MainActor
final class LANPeers {
    let identity:LANIdentity
    let name:String
    let short:String
    var grants:Set<String>
    var changed:(()->Void)?
    var didEnroll:((String,String)->Void)?
    var reportReceived:((String,MenuCheck.Result)->Void)?
    private(set) var status: LocalizedMessage = "正在发现局域网设备"
    private(set) var devices=[String:MacNode]()
    private(set) var frame:Frame?
    private var browser:NWBrowser?, listener:NWListener?
    private var bonjour=[String:NWEndpoint]()
    private var lastSeen=[String:Date]()
    private var manual=[String:String]() // Pinned certificate -> numeric IP
    private var scanning=false
    private var inflight=0
    private let bindPort:NWEndpoint.Port
    init(_ identity:LANIdentity, name:String=LocalFeed.name, short:String?=nil, grants:Set<String>,port:NWEndpoint.Port=LANWire.port) {
        self.identity=identity;self.name=name;self.short=short ?? (Access.hostKey==nil ? name : "M5")
        self.grants=grants;bindPort=port
        manual=UserDefaults.standard.dictionary(forKey:"lanPinnedAddresses") as? [String:String] ?? [:]
    }
    func start(browse:Bool=true) {
        if listener == nil {
            do {
                let l=try NWListener(using:LANWire.parameters(identity),on:bindPort)
                if browse {
                    var service=NWListener.Service(name:String(name.prefix(35))+"-"+String(identity.id.prefix(5)),type:LANWire.service,domain:"local.")
                    service.txtRecordObject=NWTXTRecord(["id":identity.id,"v":"3"])
                    l.service=service
                }
                l.newConnectionHandler={ [weak self] c in Task { @MainActor in await self?.handle(c) } }
                l.stateUpdateHandler={ [weak self,weak l] state in Task { @MainActor in
                    guard let self,let l,self.listener===l else{return}
                    if case .failed(let error)=state {self.status="局域网监听失败：\(error.localizedDescription)";self.listener=nil;l.cancel();self.changed?()}
                }}
                listener=l;l.start(queue:LANWire.queue)
            } catch {status="无法打开局域网端口：\(error.localizedDescription)";changed?()}
        }
        guard browse,browser==nil else{return}
        let b=NWBrowser(for:.bonjourWithTXTRecord(type:LANWire.service,domain:"local."),using:.tcp)
        b.browseResultsChangedHandler={ [weak self] results,_ in Task { @MainActor in
            guard let self else{return}
            var endpoints=[String:NWEndpoint]()
            for r in results {
                guard r.interfaces.contains(where:{!$0.name.hasPrefix("utun") && !$0.name.hasPrefix("ipsec")}),case .bonjour(let record)=r.metadata,let id=record.dictionary["id"], Self.validID(id),id != self.identity.id else {continue}
                endpoints[id]=r.endpoint
            }
            self.bonjour=endpoints;await self.refresh()
        }}
        b.stateUpdateHandler={ [weak self,weak b] s in Task { @MainActor in
            guard let self,let b,self.browser===b else{return}
            switch s {
            case .ready:self.status="局域网发现已开启"
            case .waiting(let err):self.status="局域网发现等待中：\(err.localizedDescription)"
            case .failed(let err):self.status="局域网发现失败：\(err.localizedDescription)";self.browser=nil;b.cancel()
            default:break
            };self.changed?()
        }}
        browser=b;b.start(queue:LANWire.queue)
    }
    static func validID(_ text:String) -> Bool {text.count==64 && text.allSatisfy {"0123456789abcdef".contains($0)}}
    private func remember(_ p:MacNode) {
        guard devices[p.id] != nil || devices.count<128 else{return}
        devices[p.id]=p;lastSeen[p.id]=Date();changed?()
    }
    func publish(_ f:Frame) {frame=f.readOnly}
    func connect(ip:String,pin:String?=nil,ticket:String?=nil) async throws -> MacNode {
        guard let e=LANWire.direct(ip) else {throw PulseError.refused("请输入本机直连网段内的 IPv4 地址")}
        let expected=pin ?? manual.first(where:{$0.value==ip})?.key
        let r=try await LANWire.exchange(LANRequest(action:"hello",name:name,ticket:ticket),to:e,pin:expected,identity:identity)
        guard r.id != identity.id else {throw PulseError.refused("这是本机的地址")}
        let p=MacNode(id:r.id,name:String(r.name.prefix(64)),short:String(r.short.prefix(32)),endpoint:e,allowed:r.allowed)
        manual[p.id]=ip;UserDefaults.standard.set(manual,forKey:"lanPinnedAddresses");remember(p)
        return p
    }
    func refresh() async {
        guard !scanning else{return};scanning=true;defer {scanning=false}
        var endpoints=devices.mapValues(\.endpoint)
        endpoints.merge(bonjour) {_,discovered in discovered}
        for (id,ip) in manual {if let e=LANWire.direct(ip) {endpoints[id]=e}}
        let local=identity,req=LANRequest(action:"hello",name:name)
        await withTaskGroup(of:MacNode?.self) { group in
            for (id,e) in endpoints.prefix(64) {group.addTask {
                guard let r=try? await LANWire.exchange(req,to:e,pin:id,identity:local) else{return nil}
                return MacNode(id:r.id,name:String(r.name.prefix(64)),short:String(r.short.prefix(32)),endpoint:e,allowed:r.allowed)
            }}
            for await p in group {if let p {remember(p)}}
        }
        for id in Array(devices.keys) where Date().timeIntervalSince(lastSeen[id] ?? .distantPast)>35 {
            devices[id]=nil;lastSeen[id]=nil
        }
        changed?()
    }
    func read(_ p:MacNode) async throws -> Frame {
        let r=try await LANWire.exchange(LANRequest(action:"read",name:name),to:p.endpoint,pin:p.id,identity:identity)
        guard r.allowed else {throw PulseError.refused("等待对方授权")}
        guard let f=r.frame,abs(f.snapshot.sample.time.timeIntervalSinceNow)<25 else {throw PulseError.stale}
        return f
    }
    private func handle(_ c:NWConnection) async {
        guard let remote=LANWire.address(c.endpoint),pulse_lan_address(remote) != 0,inflight<24 else {c.cancel();return};inflight+=1
        let limit=LANWire.arm(c);defer {inflight-=1;limit.cancel();c.cancel()}
        do {
            let req=try await LANWire.read(LANRequest.self,from:c,limit:8192)
            let id=try LANWire.fingerprint(c)
            guard id != identity.id,["hello","read","receipt"].contains(req.action) else{return}
            let label=String(req.name.prefix(64))
            if req.action=="hello",let ticket=req.ticket, let ip=LANWire.address(c.endpoint),
               acceptInvite(ticket,from:ip) {grants.insert(id);didEnroll?(id,label)}
            if let ip=LANWire.address(c.endpoint),let e=LANWire.direct(ip),devices[id]==nil {
                remember(MacNode(id:id,name:label,short:label,endpoint:e,allowed:false))
            } else if devices[id] != nil {lastSeen[id]=Date()}
            let allowed=grants.contains(id)
            if allowed,req.action=="receipt",let report=req.report,report.peerID==identity.id {reportReceived?(id,report)}
            let data = allowed && req.action=="read" && abs(frame?.snapshot.sample.time.timeIntervalSinceNow ?? 100)<25 ? frame : nil
            try await LANWire.send(LANReply(id:identity.id,name:name,short:short,allowed:allowed,frame:data),to:c)
        } catch { /* The peer may disconnect or decline local-network access. */ }
    }
    private struct Invite:Codable {let hash,ip:String;let expires:Double}
    private func acceptInvite(_ token:String,from ip:String) -> Bool {
        guard token.utf8.count==64 else{return false}
        let file=LANIdentity.folder.appendingPathComponent("pending-invite.json")
        guard let bytes=try? Data(contentsOf:file),let invite=try? JSONDecoder().decode(Invite.self,from:bytes),
              invite.expires>Date().timeIntervalSince1970,invite.ip==ip,
              SHA256.hash(data:Data(token.utf8)).map({String(format:"%02x",$0)}).joined()==invite.hash else{return false}
        do {try FileManager.default.removeItem(at:file);return true} catch {return false}
    }
    func stop() {browser?.cancel();browser=nil;listener?.cancel();listener=nil}
}
