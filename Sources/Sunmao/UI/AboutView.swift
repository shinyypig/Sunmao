import AppKit
import SwiftUI

struct AboutView: View {
    let plugins: PluginManager
    let permissions: PermissionsModel
    @Bindable var model: PluginsWindowModel

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: PluginIcon.defaultSymbol)
                .font(.system(size: 52))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(verbatim: "Sunmao 榫卯")
                .font(.title.bold())
            Text(L("Version %@", Diagnostics.version))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text(L("Free and open source, under the MIT License."))
                .padding(.top, 6)
            Button(model.hasCopiedDiagnostics ? L("Copied") : L("Copy Diagnostics")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(
                    Diagnostics.text(plugins: plugins, permissions: permissions), forType: .string)
                model.hasCopiedDiagnostics = true
            }
            .padding(.top, 14)
            Text(L("For reporting a problem. Contains versions, permissions and the state of your plugins, but none of your data."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear { model.hasCopiedDiagnostics = false }
    }
}

/// What somebody looking into a problem needs to know. In English, whatever
/// the language in use, and without paths, settings or logs.
@MainActor
enum Diagnostics {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "dev"
        return (info?["CFBundleVersion"] as? String).map { "\(version) (\($0))" } ?? version
    }

    static func text(plugins: PluginManager, permissions: PermissionsModel) -> String {
        permissions.refresh()
        var lines = [
            "Sunmao \(version)",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Displays: \(NSScreen.screens.count)",
            "Language: \(Localization.shared.current.rawValue)",
        ]
        lines += Permission.allCases.map { "\($0.rawValue): \(permissions.isGranted($0) ? "granted" : "missing")" }
        if plugins.isPaused { lines.append("All plugins paused") }
        lines.append("Plugins:")
        lines += plugins.records.map { record in
            let state = switch record.state {
            case .disabled: "disabled"
            case .paused: "paused"
            case .loading: "loading"
            case .running: "running"
            case .unresponsive: "not responding"
            case .failed: "failed"
            }
            return "- \(record.manifest?.id ?? "unreadable") \(record.manifest?.version ?? ""): \(state)"
        }
        return lines.joined(separator: "\n")
    }
}
