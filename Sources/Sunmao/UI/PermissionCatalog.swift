import Foundation

/// What a plugin permission means, in words for the person deciding whether
/// to enable the plugin. The one place these explanations live.
struct PermissionInfo: Identifiable, Equatable {
    enum Kind: Equatable {
        case ordinary
        /// Could be abused to read private data, act as the user, or send
        /// data away. Shown with a warning.
        case sensitive
        /// Not a permission this version of Sunmao has.
        case unknown
    }

    /// The name used under "permissions" in the manifest.
    let id: String
    let title: String
    let explanation: String
    let symbolName: String
    let kind: Kind
}

enum PermissionCatalog {
    /// Every permission there is, sensitive ones first. This is also the
    /// order they are listed in.
    static let all: [PermissionInfo] = [
        PermissionInfo(
            id: "input", title: "Control Mouse and Keyboard",
            explanation: "Can click, scroll and type in any app, as if you did it yourself.",
            symbolName: "keyboard", kind: .sensitive
        ),
        PermissionInfo(
            id: "screenshot", title: "Capture the Screen",
            explanation: "Can take pictures of anything on your screen, at any time.",
            symbolName: "camera.viewfinder", kind: .sensitive
        ),
        PermissionInfo(
            id: "clipboard", title: "Read and Change the Clipboard",
            explanation: "Can see everything you copy, including passwords, and replace it.",
            symbolName: "doc.on.clipboard", kind: .sensitive
        ),
        PermissionInfo(
            id: "http", title: "Use the Network",
            explanation: "Can send data to, and receive data from, the hosts it declares.",
            symbolName: "network", kind: .sensitive
        ),
        PermissionInfo(
            id: "selection", title: "Read Selected Text",
            explanation: "Can read the text you have selected in any app, at any time.",
            symbolName: "selection.pin.in.out", kind: .sensitive
        ),
        PermissionInfo(
            id: "window", title: "Manage Windows",
            explanation: "Can see the titles of all open windows, and move, resize and focus them.",
            symbolName: "macwindow.on.rectangle", kind: .sensitive
        ),
        PermissionInfo(
            id: "apps", title: "See and Open Apps",
            explanation: "Can see which apps are running, open and hide them, and open pages of the hosts it declares.",
            symbolName: "square.grid.2x2", kind: .ordinary
        ),
        PermissionInfo(
            id: "power", title: "Keep the Mac Awake",
            explanation: "Can keep the screen on and the Mac from sleeping by itself.",
            symbolName: "cup.and.saucer", kind: .ordinary
        ),
        PermissionInfo(
            id: "gesture", title: "Trackpad Gestures",
            explanation: "Can react when you tap or swipe on the trackpad with several fingers.",
            symbolName: "hand.tap", kind: .ordinary
        ),
        PermissionInfo(
            id: "hotkey", title: "Keyboard Shortcuts",
            explanation: "Can react to specific key combinations in any app. It does not see other typing.",
            symbolName: "command", kind: .ordinary
        ),
        PermissionInfo(
            id: "ocr", title: "Recognize Text",
            explanation: "Can read the text in images it already has.",
            symbolName: "text.viewfinder", kind: .ordinary
        ),
        PermissionInfo(
            id: "notify", title: "Notifications",
            explanation: "Can show notifications.",
            symbolName: "bell", kind: .ordinary
        ),
        PermissionInfo(
            id: "ui", title: "Show Its Own Interface",
            explanation: "Can show messages, lists, floating images and menu bar items, and let you pick a color.",
            symbolName: "rectangle.on.rectangle", kind: .ordinary
        ),
    ]

    static func info(for id: String) -> PermissionInfo {
        all.first { $0.id == id } ?? PermissionInfo(
            id: id, title: "Unknown Permission “\(id)”",
            explanation: "This version of Sunmao does not know this permission and ignores it.",
            symbolName: "questionmark.circle", kind: .unknown
        )
    }

    /// The permissions a manifest asks for, without duplicates: known ones
    /// in catalogue order, then unknown ones by name.
    static func requested(by manifest: PluginManifest) -> [PermissionInfo] {
        let requested = manifest.grantedPermissions
        let known = all.filter { requested.contains($0.id) }
        let unknown = requested.subtracting(known.map(\.id)).sorted()
        return known + unknown.map(info(for:))
    }
}
