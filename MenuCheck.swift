import AppKit

/// An installer can request evidence from the running menu item in this login session.
@MainActor
final class MenuCheck {
    struct Reading: Codable {
        let at: Double
        let title: String
        let watts, cpu, gpu: Double
        let fans: [Int]
    }
    struct Result: Codable {
        let version, bundlePath, localName, peerID: String
        let firstLocalAt: Double
        let samples: [Reading]
    }
    private let output: URL
    private let targetID: String?
    private var readings = [Reading]()
    private var finished = false

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: "--verify-menu"),
              arguments.indices.contains(index + 1), let nonce = UUID(uuidString: arguments[index + 1]),
              let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        if let i=arguments.firstIndex(of:"--verify-peer"), arguments.indices.contains(i+1) {targetID=arguments[i+1]} else {targetID=nil}
        output = cache.appendingPathComponent("local.macpulse.float/menu-" + nonce.uuidString + ".json")
    }

    func observe(_ button: NSStatusBarButton, hardware h: Hardware, item: NSStatusItem, monitor: Monitor) {
        guard monitor.selected?.id == targetID, let localAt=monitor.firstLocalAt, !finished, item.isVisible, button.window?.isVisible == true,
              !button.title.isEmpty, button.title.contains("RPM"), button.bounds.width > 0,
              let watts = h.sys_power, let cpu = h.cpuTemp, let gpu = h.gpuTemp, h.fans.count == 2 else { return }
        if let last = readings.last, h.at <= last.at { return }
        readings.append(Reading(at: h.at, title: button.title, watts: watts, cpu: cpu, gpu: gpu, fans: h.fans))
        guard readings.count >= 2 else { return }
        let result = Result(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                            bundlePath: Bundle.main.bundlePath, localName: LocalFeed.name, peerID: targetID ?? "local", firstLocalAt: localAt, samples: Array(readings.suffix(2)))
        do {
            try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(result).write(to: output, options: .atomic)
            finished = true
            monitor.sendReport(result)
        } catch { readings.removeFirst() }
    }
    static func record(_ id:String,report:Result) {
        guard LANPeers.validID(id), report.samples.count==2,
              let first=report.samples.first,let last=report.samples.last,
              last.at>first.at,last.at-first.at<45_000,
              abs(last.at/1000-Date().timeIntervalSince1970)<60,
              report.samples.allSatisfy({$0.title.contains("RPM") && $0.title.contains(" W") && $0.title.contains("°/") && $0.fans.count==2}) else{return}
        let url=LANIdentity.folder.appendingPathComponent("menu-"+id+".json")
        try? JSONEncoder().encode(report).write(to:url,options:.atomic)
    }

}
