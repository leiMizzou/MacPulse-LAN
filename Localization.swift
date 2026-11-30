import Foundation

enum AppLanguage: String, CaseIterable {
    case system, chinese = "zh-Hans", english = "en"
    var title: String {
        switch self {
        case .system: return L("跟随系统")
        case .chinese: return "简体中文"
        case .english: return "English"
        }
    }
}

enum L10n {
    static var preference: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "appLanguage") }
    }
    static var code: String {
        if preference != .system { return preference.rawValue }
        return Bundle.preferredLocalizations(from: ["en", "zh-Hans"]).first ?? "en"
    }
    static var locale: Locale { Locale(identifier: code) }
    static func template(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: code, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: "Localizable")
    }
}

/// Stores translation keys and arguments so live status and alerts also update when the language changes.
struct LocalizedMessage: ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
    let key: String
    let arguments: [String]
    init(stringLiteral value: String) { key = value; arguments = [] }
    init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key; arguments = stringInterpolation.arguments
    }
    static func verbatim(_ value: String) -> Self { Self(stringLiteral: value) }
    struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments = [String]()
        init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity); arguments.reserveCapacity(interpolationCount)
        }
        mutating func appendLiteral(_ literal: String) { key += literal }
        mutating func appendInterpolation<T>(_ value: T) {
            key += "{\(arguments.count)}"; arguments.append(String(describing: value))
        }
    }
    var text: String {
        var result = L10n.template(key)
        let pattern = try! NSRegularExpression(pattern: #"\{(\d+)\}"#)
        // Replace from the end so argument text is never interpreted as another placeholder.
        let matches = pattern.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard let range = Range(match.range(at: 1), in: result),
                  let index = Int(result[range]), arguments.indices.contains(index),
                  let token = Range(match.range, in: result) else { continue }
            result.replaceSubrange(token, with: arguments[index])
        }
        return result
    }
}
func L(_ message: LocalizedMessage) -> String { message.text }
