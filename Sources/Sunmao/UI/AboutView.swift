import AppKit
import SwiftUI

struct AboutView: View {
    let plugins: PluginManager
    let permissions: PermissionsModel
    @Bindable var model: PluginsWindowModel

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 88, height: 88)
                .accessibilityHidden(true)
            Text(verbatim: "Sunmao 榫卯")
                .font(.title.bold())
            Text(L("Version %@", Diagnostics.version))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            update
                .padding(.top, 6)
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
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear {
            model.hasCopiedDiagnostics = false
            model.updates.reset()
        }
    }

    private var update: some View {
        VStack(spacing: 6) {
            if case .available(let release) = model.updates.status {
                Text(L("%@ is available.", String(release.tag.dropFirst())))
                Button(L("Open Download Page")) { NSWorkspace.shared.open(release.page) }
                    .buttonStyle(.borderedProminent)
            } else {
                Button(L("Check for Updates")) { Task { await model.updates.check() } }
                    .disabled(model.updates.status == .checking)
                    .help(L("Asks GitHub once. Sunmao never does this by itself."))
                Group {
                    switch model.updates.status {
                    case .checking: Text(L("Checking…"))
                    case .upToDate: Text(L("This is the newest version."))
                    case .failed(let reason): Text(reason)
                    // Keeps its place, so that nothing jumps.
                    case .idle, .available: Text(verbatim: " ")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
            }
        }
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
