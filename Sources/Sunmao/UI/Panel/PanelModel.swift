import Foundation
import Observation

/// What the panel shows besides the plugins themselves. Made anew each time
/// the panel opens.
@MainActor
@Observable
final class PanelModel {
    private(set) var launchesAtLogin: Bool
    /// Why Launch at Login could not be changed.
    private(set) var loginMessage: String?

    init(launchesAtLogin: Bool, loginMessage: String? = nil) {
        self.launchesAtLogin = launchesAtLogin
        self.loginMessage = loginMessage
    }

    func setLaunchesAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
            loginMessage = nil
        } catch {
            loginMessage = error.localizedDescription
            LogStore.shared.log("host", .warn, "launch at login: \(error.localizedDescription)")
        }
        // What macOS made of it, not what was asked for.
        launchesAtLogin = LoginItem.isEnabled
    }
}

/// What the panel can open. Each of these closes the panel first.
struct PanelActions {
    var showPlugin: (_ id: String) -> Void
    var showPlugins: () -> Void
    var showPermissions: () -> Void
    var openPluginsFolder: () -> Void
    var openLoginItems: () -> Void
}
