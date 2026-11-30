import SwiftUI

enum Skin: String, CaseIterable {
    case dayNight, system, porcelain, graphite, fjord, pine
    var title: String {
        switch self {
        case .dayNight: return L("日夜自动")
        case .system: return L("跟随系统")
        case .porcelain: return L("瓷白")
        case .graphite: return L("墨黑")
        case .fjord: return L("雾蓝")
        case .pine: return L("松绿")
        }
    }
    var symbol: String {
        switch self {
        case .dayNight: return "sun.and.horizon"
        case .system: return "circle.lefthalf.filled"
        case .porcelain: return "sun.max"
        case .graphite: return "moon.stars"
        case .fjord: return "water.waves"
        case .pine: return "leaf"
        }
    }
    static func isDay(at date: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        (7..<19).contains(calendar.component(.hour,from:date))
    }
    func resolved(daylight: Bool, darkSystem: Bool) -> Skin {
        switch self {
        case .dayNight: return daylight ? .porcelain : .graphite
        case .system: return darkSystem ? .graphite : .porcelain
        default: return self
        }
    }
    var isDark: Bool { self == .graphite || self == .pine }
}

private extension Color {
    init(rgb: Int) {
        self.init(.sRGB, red:Double(rgb>>16 & 255)/255, green:Double(rgb>>8 & 255)/255, blue:Double(rgb & 255)/255, opacity:1)
    }
}
struct Palette {
    let background, surface, line, ink, muted, cpu, gpu, ram, watts, warn, danger: Color
    init(_ skin: Skin) {
        let colors: (Int,Int,Int,Int,Int,Int,Int,Int)
        switch skin {
        case .graphite: colors = (0x17191c,0x22252a,0x373b40,0xf3f4f3,0xb5bcc2,0x9abdf8,0xc4acf5,0x84d9ae)
        case .fjord: colors = (0xe7f0f7,0xf6fbff,0xc4d5e3,0x15364f,0x48667b,0x17659c,0x655698,0x127478)
        case .pine: colors = (0x10271f,0x1b352a,0x345142,0xe6f1e4,0xb0c6b4,0xa9c9da,0xd5bd8b,0x8bd39c)
        default: colors = (0xf8f8f6,0xffffff,0xdedfdc,0x202622,0x57645d,0x386bb0,0x7755a5,0x1a7955)
        }
        background=Color(rgb:colors.0); surface=Color(rgb:colors.1); line=Color(rgb:colors.2)
        ink=Color(rgb:colors.3); muted=Color(rgb:colors.4); cpu=Color(rgb:colors.5)
        gpu=Color(rgb:colors.6); ram=Color(rgb:colors.7)
        watts=Color(rgb:skin.isDark ? 0xedb885 : 0x9d5e27)
        warn=Color(rgb:skin.isDark ? 0xffc373 : 0x92530b)
        danger=Color(rgb:skin.isDark ? 0xffa6a0 : 0xab3530)
    }
}
