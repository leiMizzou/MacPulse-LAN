import AppKit
import SwiftUI

struct TracePoint { let at: Double; let value: Double? }
struct Trace: View {
    let points: [TracePoint]
    let tint: Color
    var body: some View {
        Canvas { context,size in
            var base = Path()
            base.move(to:CGPoint(x:0,y:size.height-1))
            base.addLine(to:CGPoint(x:size.width,y:size.height-1))
            context.stroke(base,with:.color(tint.opacity(0.15)),lineWidth:1)
            guard let end=points.last?.at else { return }
            let start=end-90_000
            var segment = [CGPoint]()
            var previous: Double?
            func draw() {
                guard let first=segment.first, let last=segment.last else { return }
                var line=Path();line.move(to:first); for pt in segment.dropFirst() {line.addLine(to:pt)}
                var fill=line; fill.addLine(to:CGPoint(x:last.x,y:size.height));fill.addLine(to:CGPoint(x:first.x,y:size.height));fill.closeSubpath()
                context.fill(fill,with:.linearGradient(Gradient(colors:[tint.opacity(0.28),tint.opacity(0.03)]),startPoint:.zero,endPoint:CGPoint(x:0,y:size.height)))
                context.stroke(line,with:.color(tint),style:StrokeStyle(lineWidth:1.5,lineCap:.round,lineJoin:.round))
                if last.x > size.width-1 {context.fill(Path(ellipseIn:CGRect(x:last.x-2.5,y:last.y-1.7,width:3.4,height:3.4)),with:.color(tint))}
            }
            for p in points where p.at >= start && p.at <= end {
                if let t=previous, p.at-t>14_000 {draw();segment.removeAll()}
                previous=p.at
                guard let value=p.value else {draw();segment.removeAll();continue}
                segment.append(CGPoint(x:1+(size.width-3)*(p.at-start)/90_000,
                                       y:2+(size.height-4)*(1-min(100,max(0,value))/100)))
            }
            draw()
        }.accessibilityHidden(true)
    }
}

private final class PanelDragView: NSView {
    override func mouseDown(with event: NSEvent) { window?.performDrag(with:event) }
}
private struct PanelDragArea: NSViewRepresentable {
    func makeNSView(context:Context) -> NSView { PanelDragView() }
    func updateNSView(_ view:NSView,context:Context) {}
}
struct Board: View {
    @ObservedObject var m: Monitor
    @Environment(\.colorScheme) var systemScheme
    var resolved: Skin { m.skin.resolved(daylight:m.daylight,darkSystem:systemScheme == .dark) }
    var p: Palette { Palette(resolved) }
    var level: Int { m.alarms.first?.level ?? 0 }
    var stateColor: Color { !m.online ? p.muted : level >= 3 ? p.danger : level > 0 ? p.warn : p.ram }
    var pressure: String { ["normal":"正常","warning":"偏高","critical":"严重"][m.snap?.sample.pressure ?? ""] ?? "未知" }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            header
            Group {
                metrics
                statusRow
                if m.detail { detail }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .background(p.background).foregroundStyle(p.ink).tint(p.ram)
        .environment(\.colorScheme, resolved.isDark ? .dark : .light)
    }
    var header: some View {
        HStack(spacing:8) {
            HStack(spacing:8) {
            Image(systemName:"waveform.path.ecg").font(.system(size:15,weight:.semibold))
                .frame(width:28,height:28).foregroundStyle(p.ram).background(p.ram.opacity(0.12),in:RoundedRectangle(cornerRadius:8))
            Menu {
                Button("本机 · "+LocalFeed.name) {m.select(nil)}
                ForEach(m.sources) { peer in Button(peer.displayName+(peer.allowed ? "" : "（待对方授权）")) {m.select(peer)} }
                Divider()
                Button("通过局域网 IP 连接…") {m.enterIP()}
                Button("刷新局域网设备") {m.refreshPeers()}
            } label: {
                Text(m.targetName).lineLimit(1).truncationMode(.tail)
                    .font(.system(size:15,weight:.semibold,design:.rounded))
            }.menuStyle(.borderlessButton).fixedSize(horizontal:false,vertical:true).help("切换监控对象")
            Circle().fill(stateColor).frame(width:6,height:6)
            Text(m.status).font(.system(size:11,weight:.medium)).foregroundStyle(p.muted)
            Spacer(minLength:4)
            }
            .background { if m.pinned { PanelDragArea().accessibilityHidden(true) } }
            Menu {
                Picker("外观",selection:$m.skin) {
                    ForEach(Skin.allCases,id:\.self) { skin in Label(skin.title,systemImage:skin.symbol).tag(skin) }
                }.pickerStyle(.inline)
            } label: { Image(systemName:"paintpalette").frame(width:24,height:24) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("外观 · "+m.skin.title).accessibilityLabel("选择外观")
            smallButton(m.pinned ? "pin.fill" : "pin", m.pinned ? "取消固定，返回菜单栏面板" : "固定为桌面浮窗") { m.togglePin?() }
            smallButton("menubar.arrow.up.rectangle","收进菜单栏") { m.tuckAway?() }
        }.padding(.horizontal,15).frame(height:51)
    }
    func smallButton(_ symbol:String,_ label:String,action:@escaping()->Void) -> some View {
        Button(action:action) { Image(systemName:symbol).font(.system(size:12,weight:.medium)).frame(width:24,height:24).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(p.muted).help(label).accessibilityLabel(label)
    }
    var metrics: some View {
        let s=m.snap?.sample
        let points=(m.snap?.history ?? []).suffix(28)
        var samples=Array(points)
        if let s, samples.last?.at != s.at { samples.append(s) }
        let powerScale = max(1,(m.hardware?.trend.compactMap(\.value).max() ?? 1)*1.1)
        return HStack(spacing:6) {
            metric("CPU",s?.cpu.map {String(Int($0.rounded()))} ?? "—","%",p.cpu,samples.map{TracePoint(at:$0.at,value:$0.cpu)})
            metric("GPU",s?.gpu.map {String(Int($0.rounded()))} ?? "—","%",p.gpu,samples.map{TracePoint(at:$0.at,value:$0.gpu)})
            metric("统一内存",s.map {String(Int(($0.memoryUsed/gib).rounded()))} ?? "—","GiB",p.ram,
                   samples.map{TracePoint(at:$0.at,value:$0.memoryTotal>0 ? 100*$0.memoryUsed/$0.memoryTotal : nil)})
            .help(s.map{"已用 "+gibText($0.memoryUsed)+" / "+gibText($0.memoryTotal)+" GiB"} ?? "等待采样")
            metric("整机估算",m.hardware?.sys_power.map {String(Int($0.rounded()))} ?? "—","W",p.watts,
                   (m.hardware?.trend ?? []).map { TracePoint(at:$0.at,value:$0.value.map { $0/powerScale*100 }) })
                .help("整机功率估算 · 最近 90 秒，纵轴随采样范围调整")
        }.padding(.horizontal,12).opacity(m.online ? 1 : 0.64)
    }
    func metric(_ label:String,_ value:String,_ unit:String,_ tint:Color,_ points:[TracePoint]) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(label).font(.system(size:11,weight:.semibold)).foregroundStyle(p.muted)
            HStack(alignment:.firstTextBaseline,spacing:3) {
                Text(value).font(.system(size:23,weight:.semibold,design:.rounded)).monospacedDigit()
                Text(unit).font(.system(size:10,weight:.medium)).foregroundStyle(p.muted)
            }
            Trace(points:points,tint:tint).frame(height:20)
        }.padding(.horizontal,7).padding(.vertical,9).frame(maxWidth:.infinity,alignment:.leading)
            .background(p.surface,in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(p.line,lineWidth:0.75))
            .accessibilityElement(children:.combine).help(label+" · 最近 90 秒")
    }
    var statusRow: some View {
        let text = !m.online ? (m.snap == nil ? "等待首次采样" : "显示上次采样") : m.alarms.first?.title ?? "内存压力"+pressure
        return VStack(spacing:0) {
            HStack(spacing:6) {
                Image(systemName: !m.online ? "antenna.radiowaves.left.and.right.slash" : level>0 ? "exclamationmark.triangle.fill" : "checkmark.circle")
                    .foregroundStyle(stateColor)
                Text(text).lineLimit(1).truncationMode(.middle).help(text)
                Spacer(minLength:4)
                if let d=m.snap?.sample.time { Text(d.formatted(date:.omitted,time:.standard)).font(.system(size:10)).monospacedDigit().foregroundStyle(p.muted) }
            }.font(.system(size:11,weight:.medium)).frame(height:31).padding(.horizontal,16)
            Rectangle().fill(p.line).frame(height:1)
            Button { m.detail.toggle() } label: {
                HStack { Label("资源与进程",systemImage:"list.bullet");Spacer(); Image(systemName:m.detail ? "chevron.up" : "chevron.down") }
                    .font(.system(size:11,weight:.semibold)).foregroundStyle(p.muted).padding(.horizontal,16).frame(height:28).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(m.detail ? "收起资源与进程" : "展开资源与进程")
        }
    }
    var detail: some View {
        VStack(alignment:.leading,spacing:8) {
            Picker("详情",selection:$m.section) {
                Text("设备").tag("设备"); Text("进程").tag("进程"); Text("记录").tag("记录")
            }.pickerStyle(.segmented).labelsHidden().padding(.top,4)
            if !m.alarms.dropFirst().isEmpty {
                Text(m.alarms.dropFirst().map(\.title).joined(separator:" · ")).font(.caption).foregroundStyle(p.warn).lineLimit(2)
            }
            if m.section == "设备" {
                device
            } else if m.section == "记录" {
                journal
            } else {
            HStack {
                Text("高占用进程").font(.system(size:13,weight:.semibold))
                Spacer()
                Picker("进程排序",selection:$m.cpuSort) {Text("内存").tag(false);Text("CPU").tag(true)}
                    .pickerStyle(.segmented).labelsHidden().frame(width:108).controlSize(.small)
            }
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach((m.snap?.processes ?? []).sorted {
                        let a=m.cpuSort ? $0.cpu : $0.ram, b=m.cpuSort ? $1.cpu : $1.ram
                        return a == b ? $0.pid < $1.pid : a>b
                    }) { row in
                        HStack(spacing:6) {
                            VStack(alignment:.leading,spacing:2) {
                                Text(row.name).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
                                Text("PID "+String(row.pid)).font(.system(size:10,design:.monospaced)).foregroundStyle(p.muted)
                            }
                            Spacer(minLength:3)
                            Text(m.cpuSort ? percent(row.cpu) : gibText(row.ram)+" GiB").font(.system(size:11,weight:.medium)).monospacedDigit()
                            if row.actionable { Button("管理"){m.manage(row)}.controlSize(.small).disabled(!m.online || m.busy) }
                            else { Image(systemName:"lock").font(.caption).frame(width:37).foregroundStyle(p.muted).help("受保护的进程") }
                        }.padding(.horizontal,9).frame(height:36)
                        Rectangle().fill(p.line).frame(height:0.6)
                    }
                }
            }.frame(maxWidth:.infinity).background(p.surface,in:RoundedRectangle(cornerRadius:8)).clipShape(RoundedRectangle(cornerRadius:8))
            }
            if !m.note.isEmpty {Text(m.note).font(.caption).foregroundStyle(p.warn).lineLimit(2)}
            HStack {
                Button(m.notifications ? "通知已开启" : "启用通知") {m.enableNotifications()}.disabled(m.notifications)
                Spacer()
                if let url=m.dashboard {Button("完整面板 ↗"){NSWorkspace.shared.open(url)}}
            }.controlSize(.small)
        }.padding(.horizontal,14).padding(.bottom,12)
    }
    func amount(_ value:Double?,_ suffix:String)->String {
        value.map { String(format:"%.1f", $0)+suffix } ?? "—"
    }
    func rate(_ value:Double?) -> String {
        guard let value else {return "—"}
        if value>=1_000_000 { return String(format:"%.1f MB/s",value/1_000_000) }
        return String(format:"%.0f KB/s",value/1000)
    }
    func band(_ title:String,_ symbol:String,_ cells:[(String,String)]) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Label(title,systemImage:symbol).font(.system(size:11,weight:.semibold)).foregroundStyle(p.muted)
            HStack(spacing:4) { ForEach(cells.indices,id:\.self) { i in attribute(cells[i].0,cells[i].1) } }
        }.padding(9).frame(maxWidth:.infinity,alignment:.leading).background(p.surface,in:RoundedRectangle(cornerRadius:8))
    }
    var device: some View {
        let h=m.online ? m.hardware : nil, s=m.snap?.sample
        let temps = [("CPU 均温",amount(h?.cpuTemp,"°C")),("GPU 均温",amount(h?.gpuTemp,"°C"))]
        let fans = (h?.fans ?? []).enumerated().map { ("风扇 "+String($0.offset+1),String($0.element)+" RPM") }
        let thermal=["normal":"正常","fair":"略高","serious":"偏高","critical":"严重"][s?.thermal ?? ""] ?? "未知"
        var swapDelta:Double?
        if let s, let before=m.snap?.history?.last(where: { $0.at <= s.at-300_000 }), s.at-before.at<315_000 {
            swapDelta=(s.swap-before.swap)/gib
        }
        return ScrollView {
            VStack(alignment:.leading,spacing:5) {
                band("散热 · "+thermal,"thermometer.medium",temps+fans)
                band("芯片与部件功率","bolt",[
                    ("芯片估算",amount(h?.chip_power," W")),("CPU",amount(h?.cpu_power," W")),("GPU",amount(h?.gpu_power," W")),
                    ("内存",amount(h?.ram_power," W")),("ANE",amount(h?.ane_power," W"))])
                band("内存与存储","internaldrive",[("交换",s.map{gibText($0.swap)+" GiB"} ?? "—"),
                    ("5 分钟变化",swapDelta.map{String(format:"%+.2f GiB",$0)} ?? "—"),
                    ("压缩",s.map{gibText($0.compressed)+" GiB"} ?? "—"),("磁盘可用",s.map{String(Int($0.storageFree/gib))+" GiB"} ?? "—")])
                band("磁盘与网络","arrow.up.arrow.down",[("磁盘读",rate(s?.diskRead)),("磁盘写",rate(s?.diskWrite)),
                    ("网络收",rate(s?.netIn)),("网络发",rate(s?.netOut))])
                if let up=m.snap?.uptime { Text("已开机 "+String(Int(up)/86400)+" 天 "+String(Int(up)/3600%24)+" 小时").font(.caption).foregroundStyle(p.muted) }
                if m.online && h==nil {Text("当前没有可用的硬件传感器读数").font(.caption).foregroundStyle(p.muted)}
            }
        }
    }
    func entry(_ e:Hardware.Entry) -> some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(Date(timeIntervalSince1970:e.at/1000).formatted(date:.abbreviated,time:.standard))
                Spacer()
                Text(amount(e.watts," W")).fontWeight(.semibold)
            }
            Text("内存 "+(e.memoryUsed.map{gibText($0)+" GiB"} ?? "—")+"   ·   GPU "+amount(e.gpuTemp,"°C"))
            if let proc=e.top.first {
                Text("占用最高  "+proc.name+"  ·  PID "+String(proc.pid)+"  ·  "+gibText(proc.ram)+" GiB")
                    .lineLimit(1).truncationMode(.middle).help(proc.name)
            }
        }.font(.caption).foregroundStyle(p.ink).padding(8).frame(maxWidth:.infinity,alignment:.leading)
            .background(p.surface,in:RoundedRectangle(cornerRadius:7))
    }
    var journal: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:6) {
                if let previous=m.hardware?.previous {Text("上次开机最后采样").font(.headline);entry(previous)}
                Text("最近采样 · 每 5 分钟展示一条").font(.caption).foregroundStyle(p.muted)
                ForEach(m.hardware?.recent ?? [],id:\.at) { e in entry(e) }
                if m.hardware?.recent.isEmpty != false {Text("等待设备提供记录").font(.callout)}
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    func attribute(_ label:String,_ value:String) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(label).font(.system(size:10)).foregroundStyle(p.muted)
            Text(value).font(.system(size:12,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.82)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
