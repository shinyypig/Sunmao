import Foundation
import Observation

/// Launch at Login as the settings show it: what macOS reports, and why a
/// change did not work.
@MainActor
@Observable
final class LoginItemModel {
    private(set) var isEnabled = LoginItem.isEnabled
    /// Why Launch at Login could not be changed.
    private(set) var message: String?

    /// The user can change this in System Settings at any time.
    func refresh() {
        isEnabled = LoginItem.isEnabled
        if isEnabled { message = nil }
    }

    func setEnabled(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
            message = nil
        } catch {
            message = error.localizedDescription
            LogStore.shared.log("host", .warn, "launch at login: \(error.localizedDescription)")
        }
        // What macOS made of it, not what was asked for.
        isEnabled = LoginItem.isEnabled
    }
}

/// What the panel can open. Each of these closes the panel first.
struct PanelActions {
    /// A plugin whose permissions have to be reviewed before it is enabled.
    var showPlugin: (_ id: String) -> Void
    var showSettings: () -> Void
}
