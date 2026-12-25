import SwiftUI

extension PluginRecord.State {
    var label: String {
        switch self {
        case .disabled: L("Disabled")
        case .paused: L("Paused")
        case .loading: L("Loading")
        case .running: L("Running")
        case .unresponsive: L("Not Responding")
        case .failed: L("Error")
        }
    }

    var color: Color {
        switch self {
        case .disabled, .paused: .secondary
        case .loading: .blue
        case .running: .green
        case .unresponsive: .orange
        case .failed: .red
        }
    }

    /// Differs in shape as well, so the state does not rest on color alone.
    var symbolName: String {
        switch self {
        case .disabled: "circle"
        case .paused: "pause.circle"
        case .loading: "circle.dotted"
        case .running: "circle.fill"
        case .unresponsive: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }

    var needsAttention: Bool {
        switch self {
        case .unresponsive, .failed: true
        case .disabled, .paused, .loading, .running: false
        }
    }

    var errorMessage: String? {
        if case .failed(let message) = self { message } else { nil }
    }
}

extension PluginManager {
    /// Reloads one plugin. For a plugin that is not enabled, or whose
    /// manifest is invalid, this only reads its folder again.
    func reload(_ record: PluginRecord) {
        // Not `setEnabled`: that would approve permissions added since.
        reload(record.id)
    }
}
