import Foundation

@main struct LocalizationTests {
    static func main() throws {
        let previous = UserDefaults.standard.object(forKey: "appLanguage")
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: "appLanguage") }
            else { UserDefaults.standard.removeObject(forKey: "appLanguage") }
        }
        func catalog(_ code: String) throws -> [String: String] {
            let url = Bundle.main.resourceURL!.appendingPathComponent(code + ".lproj/Localizable.strings")
            return try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as! [String: String]
        }
        let en = try catalog("en"), zh = try catalog("zh-Hans")
        precondition(Set(en.keys) == Set(zh.keys) && en.count >= 140)
        let tokens = try NSRegularExpression(pattern: #"\{\d+\}"#)
        func placeholders(_ text: String) -> [String] {
            tokens.matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
                String(text[Range($0.range, in: text)!])
            }.sorted()
        }
        for (key, value) in en {
            precondition(!value.isEmpty && placeholders(key) == placeholders(value), "Invalid placeholders for " + key)
            precondition(value.range(of: #"\p{Han}"#, options: .regularExpression) == nil, "Untranslated English value")
        }
        // Keep messages alive across a language switch to exercise stored status and alarm text.
        let status: LocalizedMessage = "正在连接"
        let process: LocalizedMessage = "\("worker {1}")（\(42)）占用 \("8.0") GiB"
        L10n.preference = .english
        precondition(L(status) == "Connecting")
        precondition(L(process) == "worker {1} (PID 42) is using 8.0 GiB")
        precondition(AppLanguage.system.title == "System Default")
        L10n.preference = .chinese
        precondition(L(status) == "正在连接")
        precondition(L(process) == "worker {1}（42）占用 8.0 GiB")
        precondition(AppLanguage.system.title == "跟随系统")
        L10n.preference = .system
        precondition(["en", "zh-Hans"].contains(L10n.code))
        print("Chinese/English catalogs, placeholders, live messages and system fallback passed")
    }
}
