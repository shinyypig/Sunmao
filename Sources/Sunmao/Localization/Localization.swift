import Foundation
import Observation

/// The languages Sunmao's own interface comes in.
enum Language: String, CaseIterable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    /// In the language itself, so that it can be found whatever is set now.
    var name: String {
        switch self {
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }

    fileprivate var table: [String: String] {
        switch self {
        case .english: [:]
        case .simplifiedChinese: Translations.simplifiedChinese
        }
    }

    /// The best match for the languages set in macOS.
    static var system: Language {
        // Without what was written there for this app, see `Localization`.
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        let preferred = global?["AppleLanguages"] as? [String] ?? Locale.preferredLanguages
        return preferred.lazy.compactMap { tag in
            tag.hasPrefix("zh") ? .simplifiedChinese : tag.hasPrefix("en") ? .english : nil
        }.first ?? .english
    }
}

/// Which language is in use. Changes take effect at once: views read the
/// language through `L`, and everything else listens for `didChange`.
@Observable
final class Localization: @unchecked Sendable {
    static let shared = Localization()
    static let didChange = Notification.Name("SunmaoLanguageDidChange")
    private static let key = "language"

    /// Only for SwiftUI to notice; touched on the main thread alone.
    private var revision = 0
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var language: Language
    @ObservationIgnored private var table: [String: String]

    private init() {
        language = UserDefaults.standard.string(forKey: Self.key).flatMap(Language.init) ?? .system
        table = language.table
    }

    /// Nil means whatever macOS is set to.
    @MainActor var choice: Language? {
        get {
            _ = revision
            return UserDefaults.standard.string(forKey: Self.key).flatMap(Language.init)
        }
        set {
            UserDefaults.standard.set(newValue?.rawValue, forKey: Self.key)
            // For the parts macOS draws, such as open panels, from the next
            // launch on.
            UserDefaults.standard.set(newValue.map { [$0.rawValue] }, forKey: "AppleLanguages")
            lock.lock()
            language = newValue ?? .system
            table = language.table
            lock.unlock()
            revision += 1
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
    }

    var current: Language {
        lock.lock(); defer { lock.unlock() }
        return language
    }

    fileprivate func translate(_ english: String) -> String {
        if Thread.isMainThread { _ = revision }
        lock.lock(); defer { lock.unlock() }
        return table[english] ?? english
    }
}

/// The text in the current language. The English text is the key; every `%@`
/// is replaced by the next argument. Scripts/check-translations.py finds texts
/// without a translation, so always pass a literal.
func L(_ english: String, _ arguments: String...) -> String {
    var parts = Localization.shared.translate(english).components(separatedBy: "%@")[...]
    var result = String(parts.removeFirst())
    for (part, argument) in zip(parts, arguments) { result += argument + part }
    return result
}
