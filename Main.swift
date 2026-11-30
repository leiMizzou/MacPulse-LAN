import AppKit
import SwiftUI
import Combine
import UserNotifications
import ServiceManagement

final class FloatPanel: NSPanel {
    var tuck: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { tuck?() }
}
struct BoardContainer: View {
    @ObservedObject var monitor: Monitor
    let rounded: Bool
    var body: some View {
        Board(m:monitor).frame(width:monitor.panelSize.width,height:monitor.panelSize.height)
            .clipShape(RoundedRectangle(cornerRadius:rounded ? 14 : 0))
    }
}
@MainActor
final class Delegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSPopoverDelegate {
    var panel: FloatPanel!
    let popover = NSPopover()
    var statusItem: NSStatusItem!
    let monitor = Monitor()
    private var stateObserver: AnyCancellable?
    private var clock: Timer?
    private var lastIconDismissal = -TimeInterval.infinity
    private var iconSymbol = ""
    private var savedPosition = false
    private lazy var showsReadings = UserDefaults.standard.object(forKey: "menuSensorReadings") == nil ? !monitor.onHost : UserDefaults.standard.bool(forKey: "menuSensorReadings")
    private let menuCheck = MenuCheck(arguments: CommandLine.arguments)
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        let rect = NSRect(origin:.zero,size:monitor.panelSize)
        panel = FloatPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title=L("M5 资源浮窗"); panel.level = .floating; panel.isFloatingPanel=true; panel.isReleasedWhenClosed=false
        panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=true
        panel.isMovableByWindowBackground=true;panel.hidesOnDeactivate=false
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.contentView=NSHostingView(rootView:BoardContainer(monitor:monitor,rounded:true))
        savedPosition=panel.setFrameUsingName("M5PulseFloatPosition")
        panel.setFrameAutosaveName("M5PulseFloatPosition")
        panel.tuck = { [weak self] in self?.hideAll() }
        popover.contentViewController=NSHostingController(rootView:BoardContainer(monitor:monitor,rounded:false))
        popover.behavior = .transient; popover.animates=false; popover.delegate=self
        monitor.resize = { [weak self] in self?.resize() }
        monitor.refreshAppearance = { [weak self] in self?.applyAppearance() }
        monitor.togglePin = { [weak self] in self?.togglePin() }
        monitor.tuckAway = { [weak self] in self?.hideAll() }
        statusItem=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        if let button=statusItem.button {
            button.target=self;button.action=#selector(statusClick(_:));button.sendAction(on:[.leftMouseUp,.rightMouseUp])
            button.setAccessibilityLabel(L("Mac 资源监控"))
        }
        stateObserver=monitor.objectWillChange.receive(on:RunLoop.main).sink { [weak self] _ in self?.updateStatusItem() }
        updateStatusItem();applyAppearance();resize()
        let timer=Timer(timeInterval:15,target:self,selector:#selector(tick),userInfo:nil,repeats:true)
        RunLoop.main.add(timer,forMode:.common);clock=timer
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(tick),name:NSWorkspace.didWakeNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(tick),name:.NSSystemClockDidChange,object:nil)
        if monitor.pinned { showPanel() }
        monitor.begin()
        let path=Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let userApps=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").resolvingSymlinksInPath().path
        if ["/Applications/",userApps+"/"].contains(where:{path.hasPrefix($0)}), !UserDefaults.standard.bool(forKey:"configuredLogin") {
            do {
                if SMAppService.mainApp.status == .notRegistered { try SMAppService.mainApp.register() }
                UserDefaults.standard.set(true,forKey:"configuredLogin")
            } catch { monitor.note="可从菜单栏设置登录时打开。" }
        }
    }
    @objc func tick() {
        let day=Skin.isDay(at:Date())
        if day != monitor.daylight { monitor.daylight=day;applyAppearance() }
    }
    func applyAppearance() {
        if panel != nil { panel.title = L("M5 资源浮窗"); updateStatusItem(); resize() }
        let chosen=monitor.skin
        let appearance: NSAppearance? = chosen == .system ? nil :
            NSAppearance(named: chosen.resolved(daylight:monitor.daylight,darkSystem:false).isDark ? .darkAqua : .aqua)
        panel.appearance=appearance;popover.appearance=appearance
    }
    func updateStatusItem() {
        guard let button=statusItem?.button else {return}
        let symbol:String
        if !monitor.online && monitor.status.key != "正在连接" {symbol="bolt.slash"}
        else if !monitor.alarms.isEmpty {symbol="exclamationmark.triangle.fill"}
        else {symbol="waveform.path.ecg"}
        if symbol != iconSymbol {
            let icon=NSImage(systemSymbolName:symbol,accessibilityDescription:L("Mac 资源监控"))
            icon?.isTemplate=true;button.image=icon;iconSymbol=symbol
        }
        var tip=monitor.targetName+" · "+L(monitor.status)
        if monitor.online, let s=monitor.snap?.sample {tip+=L("\nCPU \(percent(s.cpu))   GPU \(percent(s.gpu))   内存 \(gibText(s.memoryUsed)) GiB")}
        let live = monitor.online ? monitor.hardware.flatMap {
            abs(Date(timeIntervalSince1970: $0.at / 1000).timeIntervalSinceNow) <= 20 ? $0 : nil
        } : nil
        var title = monitor.shortName + " · " + (monitor.online ? L("等待传感器") : L(monitor.status))
        if monitor.online, live == nil, let s=monitor.snap?.sample {title=monitor.shortName+"  CPU "+percent(s.cpu)+"  "+gibText(s.memoryUsed)+" GiB"}
        if let h = live {
            func rounded(_ value: Double?) -> String {
                value.map { String(format: "%.0f", $0) } ?? "—"
            }
            let watts = rounded(h.sys_power)
            let cpu = rounded(h.cpuTemp), gpu = rounded(h.gpuTemp)
            let fans = h.fans.isEmpty ? "—" : h.fans.map(String.init).joined(separator: "/")
            title = monitor.shortName + "  " + watts + " W  " + cpu + "°/" + gpu + "°  " + fans + " RPM"
            tip += L("\n整机估算 \(watts) W   CPU \(cpu) °C   GPU \(gpu) °C")
            tip += L("\n风扇 \(fans) RPM")
        }
        if let alarm=monitor.alarms.first {tip+="\n"+L(alarm.title)}
        statusItem.length = showsReadings ? NSStatusItem.variableLength : NSStatusItem.squareLength
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        button.imagePosition = showsReadings ? .imageLeading : .imageOnly
        button.title = showsReadings ? title : ""
        button.toolTip=tip
        button.setAccessibilityLabel(tip)
        if let h = live { menuCheck?.observe(button, hardware: h, item: statusItem, monitor: monitor) }
    }
    func resize() {
        let size=monitor.panelSize
        popover.contentSize=size
        var frame=NSRect(x:panel.frame.minX,y:panel.frame.maxY-size.height,width:size.width,height:size.height)
        if let screen=(panel.screen ?? NSScreen.main)?.visibleFrame {
            if !savedPosition || !screen.intersects(frame) {
                frame.origin=CGPoint(x:screen.maxX-size.width-18,y:screen.maxY-size.height-14)
            }
            frame.origin.x=max(screen.minX,min(frame.minX,screen.maxX-size.width))
            frame.origin.y=max(screen.minY,min(frame.minY,screen.maxY-size.height))
        }
        panel.setFrame(frame,display:panel.isVisible)
    }
    @objc func statusClick(_ sender:NSStatusBarButton) {
        let event=NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            let menu=makeMenu()
            menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.minY-3),in:sender)
        } else if panel.isVisible || popover.isShown {
            hideAll()
        } else if ProcessInfo.processInfo.systemUptime-lastIconDismissal > 0.32 { showPanel() }
    }
    func popoverDidClose(_ notification:Notification) {
        if let b=statusItem.button,let w=b.window,w.convertToScreen(b.convert(b.bounds,to:nil)).contains(NSEvent.mouseLocation) {
            lastIconDismissal=ProcessInfo.processInfo.systemUptime
        }
    }
    @objc func showPanel() {
        guard let button=statusItem?.button else {return}
        tick();resize();monitor.updatePermission()
        NSApp.activate(ignoringOtherApps:true)
        if monitor.pinned { panel.makeKeyAndOrderFront(nil); savedPosition=true }
        else if !popover.isShown {
            popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
    func setPin(_ pinned:Bool) {
        monitor.pinned=pinned;UserDefaults.standard.set(pinned,forKey:"pinnedPanel")
    }
    @objc func togglePin() {
        panel.orderOut(nil);popover.performClose(nil)
        setPin(!monitor.pinned);showPanel()
    }
    @objc func hideAll() {
        panel.orderOut(nil);popover.performClose(nil)
        if monitor.pinned {setPin(false)}
    }
    func add(_ m:NSMenu,_ title:String,_ selector:Selector)->NSMenuItem {
        let i=NSMenuItem(title:title,action:selector,keyEquivalent:"");i.target=self;m.addItem(i);return i
    }
    func makeMenu()->NSMenu {
        let menu=NSMenu()
        if panel.isVisible || popover.isShown {_ = add(menu,L("收进菜单栏"),#selector(hideAll))}
        else {_ = add(menu,L("打开资源面板"),#selector(showPanel))}
        _ = add(menu,monitor.pinned ? L("取消固定") : L("固定为桌面浮窗"),#selector(togglePin))
        add(menu,L("菜单栏显示传感器读数"),#selector(toggleReadings)).state = showsReadings ? .on : .off
        let targets=NSMenu(), source=NSMenuItem(title:L("监控对象"),action:nil,keyEquivalent:"")
        add(targets,L("本机 · ")+LocalFeed.name,#selector(chooseMac(_:))).state=monitor.selected == nil ? .on : .off
        for peer in monitor.sources {
            let i=add(targets,peer.displayName+(peer.allowed ? "" : L("（待对方授权）")),#selector(chooseMac(_:)));i.representedObject=peer;i.state=monitor.selected?.id==peer.id ? .on : .off
        }
        targets.addItem(.separator());_ = add(targets,L("通过局域网 IP 连接…"),#selector(connectIP));_ = add(targets,L("刷新局域网设备"),#selector(refreshPeers))
        source.submenu=targets;menu.addItem(source)
        let viewers=NSMenu(), sharing=NSMenuItem(title:L("允许哪些 Mac 查看本机"),action:nil,keyEquivalent:"")
        viewers.addItem(withTitle:L(monitor.networkStatus),action:nil,keyEquivalent:"")
        viewers.addItem(withTitle:L("本机指纹 ")+monitor.deviceMark,action:nil,keyEquivalent:"")
        viewers.addItem(.separator())
        for peer in monitor.peers {
            let i=add(viewers,peer.name+" · "+peer.mark,#selector(changeGrant(_:)))
            i.representedObject=peer;i.state=monitor.grants.contains(peer.id) ? .on : .off
        }
        if !monitor.grants.isEmpty {viewers.addItem(.separator());_ = add(viewers,L("撤销全部查看授权"),#selector(stopSharing))}
        sharing.submenu=viewers;menu.addItem(sharing);menu.addItem(.separator())
        let theme=NSMenuItem(title:L("外观"),action:nil,keyEquivalent:"");let skins=NSMenu()
        for skin in Skin.allCases {
            if skin == .porcelain {skins.addItem(.separator())}
            let item=add(skins,skin.title,#selector(selectSkin(_:)));item.representedObject=skin.rawValue
            item.image=NSImage(systemSymbolName:skin.symbol,accessibilityDescription:nil)
            item.state=skin == monitor.skin ? .on : .off
        }
        let languages = NSMenu(), languageItem = NSMenuItem(title: L("语言"), action: nil, keyEquivalent: "")
        for language in AppLanguage.allCases {
            let item = add(languages, language.title, #selector(selectLanguage(_:)))
            item.representedObject = language.rawValue
            item.state = monitor.language == language ? .on : .off
        }
        languageItem.submenu = languages; menu.addItem(languageItem)
        theme.submenu=skins;menu.addItem(theme);menu.addItem(.separator())
        _ = add(menu,L("启用系统通知"),#selector(enableAlerts))
        if monitor.onHost {_ = add(menu,L("复制 M5 管理面板访问码"),#selector(copyDashboardCode))}

        add(menu,L("登录时打开"),#selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator());_ = add(menu,L("退出浮窗"),#selector(quit));return menu
    }
    @objc func selectLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let language = AppLanguage(rawValue: raw) else { return }
        monitor.language = language
    }
    @objc func selectSkin(_ sender:NSMenuItem) {
        if let id=sender.representedObject as? String, let skin=Skin(rawValue:id) {monitor.skin=skin}
    }
    @objc func chooseMac(_ item:NSMenuItem) {monitor.select(item.representedObject as? MacNode)}
    @objc func changeGrant(_ item:NSMenuItem) {if let peer=item.representedObject as? MacNode {monitor.grant(peer)}}
    @objc func connectIP() {monitor.enterIP()}
    @objc func refreshPeers() {monitor.refreshPeers()}
    @objc func stopSharing() {monitor.revokeAll()}
    @objc func toggleReadings() {
        showsReadings.toggle()
        UserDefaults.standard.set(showsReadings, forKey: "menuSensorReadings")
        updateStatusItem()
    }
    @objc func copyDashboardCode() {
        guard let key=Access.hostKey else {return}
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(key,forType:.string)
    }
    @objc func enableAlerts() { monitor.enableNotifications() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func toggleLogin() {
        Task {
            do {
                if SMAppService.mainApp.status == .enabled { try await SMAppService.mainApp.unregister() }
                else { try SMAppService.mainApp.register() }
                if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } catch { monitor.note = "登录项设置失败：\(error.localizedDescription)"; monitor.detail = true; showPanel() }
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool { showPanel();return false }
    func applicationDidBecomeActive(_ notification: Notification) { if panel != nil { tick(); monitor.updatePermission() } }
    nonisolated func userNotificationCenter(_ c:UNUserNotificationCenter,willPresent n:UNNotification,
                                         withCompletionHandler f:@escaping(UNNotificationPresentationOptions)->Void) { f([.banner,.sound]) }
    nonisolated func userNotificationCenter(_ c:UNUserNotificationCenter,didReceive r:UNNotificationResponse,
                                         withCompletionHandler f:@escaping()->Void) {
        Task { @MainActor in self.monitor.detail = true; self.showPanel(); f() }
    }
}
@main
struct M5Pulse {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--lan-id") {
            do {print(try LANIdentity.load().id);exit(0)} catch {fputs(L("无法读取局域网身份\n"),stderr);exit(1)}
        }
        let app = NSApplication.shared
        let delegate = Delegate()
        app.setActivationPolicy(.accessory); app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
