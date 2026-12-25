import SwiftUI

extension PluginRecord.State {
    var label: String {
        switch self {
        case .disabled: "Disabled"
        case .loading: "Loading"
        case .running: "Running"
        case .unresponsive: "Not Responding"
        case .failed: "Error"
        }
    }

    var color: Color {
        switch self {
        case .disabled: .secondary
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
        case .loading: "circle.dotted"
        case .running: "circle.fill"
        case .unresponsive: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }

    var needsAttention: Bool {
        switch self {
        case .unresponsive, .failed: true
        case .disabled, .loading, .running: false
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
        if record.manifest != nil, isEnabled(record.id) {
            // Enabling an enabled plugin loads it afresh.
            setEnabled(record.id, true)
        } else {
            rescan()
        }
    }
}
