import ServiceManagement

/// Whether Sunmao starts when the user logs in.
///
/// Nothing is stored here: macOS keeps the setting, and the user can change
/// it in System Settings at any time, so ask again whenever it is shown.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Throws a `Failure`, whose message is meant for the user, when macOS
    /// refuses or needs the user's approval first.
    static func setEnabled(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        guard enabled else {
            // Unregistering what is not registered is an error; it is also
            // exactly what was asked for.
            guard service.status == .enabled || service.status == .requiresApproval else { return }
            do { try service.unregister() } catch { throw Failure(error) }
            return
        }

        guard service.status != .enabled else { return }
        do {
            try service.register()
        } catch {
            // Also thrown when the item is registered but turned off in
            // System Settings, which the status tells apart.
            guard service.status == .requiresApproval else { throw Failure(error) }
        }
        if service.status == .requiresApproval { throw Failure.needsApproval }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    enum Failure: LocalizedError {
        case needsApproval
        case badSignature
        case other(String)

        init(_ error: Error) {
            let error = error as NSError
            switch error.code {
            case kSMErrorLaunchDeniedByUser: self = .needsApproval
            case kSMErrorInvalidSignature: self = .badSignature
            default: self = .other(error.localizedDescription)
            }
        }

        var errorDescription: String? {
            switch self {
            case .needsApproval:
                L("Allow Sunmao under Login Items in System Settings to start it at login.")
            case .badSignature:
                L("macOS does not accept this copy’s code signature for starting at login.")
            case .other(let message):
                L("Could not change Launch at Login: %@", message)
            }
        }
    }
}
