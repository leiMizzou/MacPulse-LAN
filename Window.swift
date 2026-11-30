import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class Monitor: ObservableObject {
    @Published var language = L10n.preference {
        didSet { L10n.preference = language; refreshAppearance?() }
    }
    @Published var cpuSort = false
    @Published var snap: Snapshot?
    @Published var hardware: Hardware?
    @Published var section = "device"
    @Published var alarms = [Alarm]()
    @Published var online = false
    @Published var detail = false { didSet { resize?() } }
    @Published var note: LocalizedMessage = ""
    @Published var status: LocalizedMessage = "正在连接"
    @Published var busy = false
    @Published var notifications = false
    @Published var skin = Skin(rawValue: UserDefaults.standard.string(forKey:"skin") ?? "") ?? .dayNight {
        didSet {
            UserDefaults.standard.set(skin.rawValue, forKey:"skin")
            refreshAppearance?()
        }
    }
    @Published var daylight = Skin.isDay(at:Date())
    @Published var pinned = UserDefaults.standard.bool(forKey:"pinnedPanel")
    var refreshAppearance: (() -> Void)?
    var togglePin: (() -> Void)?
    var tuckAway: (() -> Void)?
    var resize: (() -> Void)?
    var panelSize: CGSize { CGSize(width:L10n.code == "en" ? 440 : 392,height:detail ? 540 : 198) }
    let onHost = Access.hostKey != nil
    let api = API(local)
    private let key = Access.hostKey ?? ""
    private let feed = LocalFeed()
    private var lan: LANPeers?
    private var cached: Frame?
    private var remoteTask: Task<Void,Never>?
    private var discoveryTask: Task<Void,Never>?
    private var generation = 0
    private var rules = AlertRules()
    private var lastSample: Date?
    private var failSince: Date?
    private var announced = Set<String>()
    private var sent = [String:Date]()
    @Published var peers = [MacNode]()
    @Published var sources = [MacNode]()
    @Published var grants = Set(UserDefaults.standard.stringArray(forKey:"lanViewerCertificates") ?? [])
    @Published var selected: MacNode?
    @Published var networkStatus: LocalizedMessage = "正在发现局域网中的 Mac"
    private(set) var firstLocalAt: Double?
    private var installerTarget: String? = {
        let args=CommandLine.arguments
        guard let i=args.firstIndex(of:"--verify-peer"), args.indices.contains(i+1) else {return nil}
        return args[i+1]
    }()
    var targetName: String { selected?.displayName ?? (onHost ? L("M5 Ultra · 本机") : L("本机")) }
    var shortName: String { selected.map { $0.short } ?? (onHost ? "M5" : L("本机")) }
    var dashboard: URL? { selected == nil && onHost ? local : nil }
    func begin() {
        updatePermission()
        Task { [self] in
            do {
                let identity=try await Task.detached {try LANIdentity.load()}.value
                let service=LANPeers(identity,grants:grants);lan=service
                service.changed={ [weak self] in self?.updateDevices() }
                service.didEnroll={ [weak self] id,_ in self?.grants.insert(id);self?.applyGrants() }
                service.reportReceived={ id,report in MenuCheck.record(id,report:report) }
                service.start()
                if let cached {service.publish(cached)}
                await installConnection()
            } catch {networkStatus = .verbatim(error.localizedDescription)}
        }
        Task {
            while !Task.isCancelled {
                do {
                    let frame=try await feed.next()
                    cached=frame
                    lan?.publish(frame)
                    if selected == nil { accept(frame); if firstLocalAt == nil {firstLocalAt=frame.snapshot.sample.at} }
                    tryInstallerSelection()
                } catch {if selected == nil {disconnected()}}
                try? await Task.sleep(nanoseconds:4_000_000_000)
            }
        }
        Task {
            while !Task.isCancelled {
                refreshPeers()
                try? await Task.sleep(nanoseconds:18_000_000_000)
            }
        }
    }
    private func updateDevices() {
        guard let lan else{return}
        peers=lan.devices.values.sorted {$0.name.localizedStandardCompare($1.name) == .orderedAscending}
        sources=peers
        networkStatus=lan.status
        tryInstallerSelection()
    }
    func refreshPeers() {
        guard discoveryTask==nil,let lan else{return}
        discoveryTask=Task { defer {discoveryTask=nil};lan.start();await lan.refresh() }
    }
    private func tryInstallerSelection() {
        guard firstLocalAt != nil,let id=installerTarget,let p=peers.first(where:{$0.id==id && $0.allowed}) else{return}
        select(p)
    }
    func grant(_ peer: MacNode) {
        if grants.contains(peer.id) {grants.remove(peer.id)} else {grants.insert(peer.id)}
        applyGrants()
    }
    func revokeAll() {grants.removeAll();applyGrants()}
    private func applyGrants() {
        UserDefaults.standard.set(grants.sorted(),forKey:"lanViewerCertificates")
        lan?.grants=grants
        if let cached {lan?.publish(cached)}
    }
    var deviceMark:String {lan.map{String($0.identity.id.prefix(10)).uppercased()} ?? "…"}
    func enterIP() {
        let a=NSAlert();a.messageText=L("通过局域网 IP 连接");a.informativeText=L("输入对方 Mac 的 IPv4 地址。设备主人可以在菜单栏授权查看。")
        let box=NSTextField(frame:NSRect(x:0,y:0,width:260,height:25));box.placeholderString=L("对方 Mac 的局域网 IPv4 地址")
        a.accessoryView=box;a.addButton(withTitle:L("连接"));a.addButton(withTitle:L("取消"));a.window.initialFirstResponder=box
        NSApp.activate(ignoringOtherApps:true)
        guard a.runModal() == .alertFirstButtonReturn,let lan else{return}
        let ip=box.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        Task {
            do {let peer=try await lan.connect(ip:ip);select(peer)}
            catch {let m=NSAlert();m.messageText=L("局域网连接未完成");m.informativeText=error.localizedDescription;m.runModal()}
        }
    }
    private struct Setup:Decodable {let ip,pin,ticket:String}
    private func installConnection() async {
        let args=CommandLine.arguments
        guard let lan,let i=args.firstIndex(of:"--lan-setup"),args.indices.contains(i+1),
              let n=UUID(uuidString:args[i+1]) else{return}
        let file=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("local.macpulse.float/setup-"+n.uuidString+".json")
        guard let data=try? Data(contentsOf:file),let setup=try? JSONDecoder().decode(Setup.self,from:data),
              setup.pin==installerTarget else{return}
        for _ in 0..<25 {
            if let p=try? await lan.connect(ip:setup.ip,pin:setup.pin,ticket:setup.ticket),p.allowed {
                try? FileManager.default.removeItem(at:file);tryInstallerSelection();return
            }
            try? await Task.sleep(nanoseconds:2_000_000_000)
        }
        try? FileManager.default.removeItem(at:file)
    }
    func sendReport(_ r:MenuCheck.Result) {
        guard let p=selected,let lan else{return}
        Task {
            for _ in 0..<3 {
                if let reply=try? await LANWire.exchange(LANRequest(action:"receipt",name:LocalFeed.name,report:r),to:p.endpoint,pin:p.id,identity:lan.identity),reply.allowed {return}
                try? await Task.sleep(nanoseconds:2_000_000_000)
            }
        }
    }
    func select(_ peer:MacNode?) {
        installerTarget=nil
        guard selected?.id != peer?.id else{return}
        generation += 1;let version=generation
        remoteTask?.cancel();selected=peer;snap=nil;hardware=nil;online=false
        alarms=[];rules=AlertRules();lastSample=nil;failSince=nil;announced=[];sent=[:];note="";status="正在连接"
        guard let peer else {if let cached, abs(cached.snapshot.sample.time.timeIntervalSinceNow)<25 {accept(cached)};return}
        remoteTask=Task {
            while !Task.isCancelled {
                do {
                    guard let lan else {throw PulseError.stale}
                    let frame=try await lan.read(lan.devices[peer.id] ?? peer)
                    guard version==generation,!Task.isCancelled else{return}
                    accept(frame.readOnly)
                } catch { guard version==generation,!Task.isCancelled else{return};disconnected();if case PulseError.refused(let message)=error {status=message} }
                try? await Task.sleep(nanoseconds:4_000_000_000)
            }
        }
    }
    private func accept(_ frame:Frame) {
        let d=frame.snapshot
        if lastSample.map({ d.sample.time.timeIntervalSince($0)>20 || d.sample.time<$0 }) == true {rules=AlertRules()}
        if !UserDefaults.standard.bool(forKey:"askedForNotifications") {
            UserDefaults.standard.set(true,forKey:"askedForNotifications");enableNotifications()
        }
        snap=d;hardware=frame.hardware.flatMap {abs(Date(timeIntervalSince1970:$0.at/1000).timeIntervalSinceNow)<=20 ? $0 : nil}
        online=true;failSince=nil;status="实时";lastSample=d.sample.time
        alarms=rules.evaluate(d.sample,d.processes);announce(alarms)
    }
    private func disconnected() {
        online=false;snap=nil;hardware=nil;alarms=[];rules=AlertRules()
        status=selected == nil ? "采样停更" : "已离线或共享已关闭"
        if failSince == nil {failSince=Date()}
        if Date().timeIntervalSince(failSince!)>=30 {announce([Alarm(id:"offline",title:"\(targetName) 监控已离线",level:2,delay:0)])}
    }
    private func announce(_ items: [Alarm]) {
        let now = Date()
        let ids = Set(items.map(\.id))
        sent = sent.filter { now.timeIntervalSince($0.value) < 600 }
        let fresh = items.filter { !announced.contains($0.id) && sent[$0.id] == nil }
        announced = ids
        guard notifications, let top = fresh.first else { return }
        for a in fresh { sent[a.id] = now }
        let n = UNMutableNotificationContent()
        n.title = targetName + " · " + L(top.title)
        n.body = top.id == "offline" ? L("无法取得新的资源采样。") : L("打开「M5 资源浮窗」查看最新采样与高占用进程。")
        n.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "M5Pulse."+top.id,content:n,trigger:nil))
    }
    func updatePermission() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let enabled = [.authorized,.provisional].contains(settings.authorizationStatus)
            if enabled && !notifications { announced.removeAll() }
            notifications = enabled
        }
    }
    func enableNotifications() {
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .denied {
                if let u = URL(string:"x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(u) }
            } else { _ = try? await center.requestAuthorization(options:[.alert,.sound]) }
            updatePermission()
        }
    }
    func manage(_ row: ProcessRow) {
        guard selected == nil, onHost, online, row.actionable, !busy, let sample = snap?.sample, Date().timeIntervalSince(sample.time) < 25 else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let plan = try await api.prepare(row, key)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L("处理 M5 Ultra 上的 \(plan.name)？")
                alert.informativeText = L("PID \(plan.pid)   ·   采样时占用 \(gibText(row.ram)) GiB\n请求退出会发送退出信号。强制结束会立即中断该进程及其正在处理的任务。")
                alert.addButton(withTitle:L("取消")); alert.addButton(withTitle:L("请求退出")); alert.addButton(withTitle:L("强制结束"))
                alert.buttons.last?.hasDestructiveAction = true
                NSApp.activate(ignoringOtherApps: true)
                alert.window.level = .floating
                let choice = alert.runModal()
                guard choice == .alertSecondButtonReturn || choice == .alertThirdButtonReturn else { return }
                guard selected == nil, online, let latest = snap, Date().timeIntervalSince(latest.sample.time) < 25,
                      latest.processes.contains(where: { $0.id == row.id && $0.actionable }) else {
                    note = "采样已变化，请重新选择进程。"; return
                }
                try await api.stop(plan, force: choice == .alertThirdButtonReturn, key: key)
                note = "已向 \(plan.name)（\(plan.pid)）发送信号"
            } catch { note = .verbatim(error.localizedDescription) }
        }
    }
}
