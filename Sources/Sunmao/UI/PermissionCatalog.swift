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
    static var all: [PermissionInfo] { [
        PermissionInfo(
            id: "input", title: L("Control Mouse and Keyboard"),
            explanation: L("Can click, scroll and type in any app, as if you did it yourself."),
            symbolName: "keyboard", kind: .sensitive
        ),
        PermissionInfo(
            id: "screen", title: L("See the Screen"),
            explanation: L("Can take pictures of anything on your screen, at any time."),
            symbolName: "eye", kind: .sensitive
        ),
        PermissionInfo(
            id: "clipboard", title: L("Read and Change the Clipboard"),
            explanation: L("Can see everything you copy, including passwords, and replace it."),
            symbolName: "doc.on.clipboard", kind: .sensitive
        ),
        PermissionInfo(
            id: "http", title: L("Use the Network"),
            explanation: L("Can send data to, and receive data from, the hosts it declares."),
            symbolName: "network", kind: .sensitive
        ),
        PermissionInfo(
            id: "bluetooth", title: L("Use Bluetooth Devices"),
            explanation: L("Can connect to paired devices that have the services it declares, control them, and exchange data with them."),
            symbolName: "headphones", kind: .sensitive
        ),
        PermissionInfo(
            id: "selection", title: L("Read Selected Text"),
            explanation: L("Can read the text you have selected in any app, at any time."),
            symbolName: "selection.pin.in.out", kind: .sensitive
        ),
        PermissionInfo(
            id: "window", title: L("Manage Windows"),
            explanation: L("Can see the titles of all open windows, and move, resize and focus them."),
            symbolName: "macwindow.on.rectangle", kind: .sensitive
        ),
        PermissionInfo(
            id: "screenshot", title: L("Take Screenshots"),
            explanation: L("Can let you pick a window or an area, and gets the picture of what you picked."),
            symbolName: "camera.viewfinder", kind: .ordinary
        ),
        PermissionInfo(
            id: "clipboardWrite", title: L("Write to the Clipboard"),
            explanation: L("Can put something on the clipboard. It does not see what is on it."),
            symbolName: "square.and.pencil", kind: .ordinary
        ),
        PermissionInfo(
            id: "apps", title: L("See and Open Apps"),
            explanation: L("Can see which apps are running, open and hide them, and open the pages and app links it declares."),
            symbolName: "square.grid.2x2", kind: .ordinary
        ),
        PermissionInfo(
            id: "inputSource", title: L("Switch Input Sources"),
            explanation: L("Can see and change which keyboard layout or input method is in use. It does not see what you type."),
            symbolName: "globe", kind: .ordinary
        ),
        PermissionInfo(
            id: "power", title: L("Keep the Mac Awake"),
            explanation: L("Can keep the screen on and the Mac from sleeping by itself."),
            symbolName: "cup.and.saucer", kind: .ordinary
        ),
        PermissionInfo(
            id: "gesture", title: L("Trackpad Gestures"),
            explanation: L("Can react when you tap or swipe on the trackpad with several fingers."),
            symbolName: "hand.tap", kind: .ordinary
        ),
        PermissionInfo(
            id: "hotkey", title: L("Keyboard Shortcuts"),
            explanation: L("Can react to specific key combinations in any app. It does not see other typing."),
            symbolName: "command", kind: .ordinary
        ),
        PermissionInfo(
            id: "ocr", title: L("Recognize Text"),
            explanation: L("Can read the text in images it already has."),
            symbolName: "text.viewfinder", kind: .ordinary
        ),
        PermissionInfo(
            id: "notify", title: L("Notifications"),
            explanation: L("Can show notifications."),
            symbolName: "bell", kind: .ordinary
        ),
        PermissionInfo(
            id: "ui", title: L("Show Its Own Interface"),
            explanation: L("Can show messages, lists, floating images and menu bar items, and let you pick a color."),
            symbolName: "rectangle.on.rectangle", kind: .ordinary
        ),
    ] }

    static func info(for id: String) -> PermissionInfo {
        all.first { $0.id == id } ?? PermissionInfo(
            id: id, title: L("Unknown Permission “%@”", id),
            explanation: L("This version of Sunmao does not know this permission and ignores it."),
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
