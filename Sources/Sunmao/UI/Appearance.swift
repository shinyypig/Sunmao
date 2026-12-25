import AppKit
import Observation

/// Light or dark, for all of Sunmao's windows and overlays.
@MainActor
@Observable
final class Appearance {
    enum Choice: String, CaseIterable {
        case system, light, dark

        var label: String {
            switch self {
            case .system: L("Same as macOS")
            case .light: L("Light")
            case .dark: L("Dark")
            }
        }

        fileprivate var appearance: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    static let shared = Appearance()
    private static let key = "appearance"

    var choice = UserDefaults.standard.string(forKey: key).flatMap(Choice.init) ?? .system {
        didSet {
            UserDefaults.standard.set(choice.rawValue, forKey: Self.key)
            apply()
        }
    }

    func apply() { NSApp.appearance = choice.appearance }
}
