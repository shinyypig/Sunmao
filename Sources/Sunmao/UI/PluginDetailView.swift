import SwiftUI

/// Everything about one plugin: what it is, what it may do, how it is doing.
struct PluginDetailView: View {
    enum Tab {
        case overview, log
    }

    let plugins: PluginManager
    let record: PluginRecord
    let isEnabled: Bool
    let feed: LogFeed
    @Binding var tab: Tab

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $tab) {
                Text("Overview").tag(Tab.overview)
                Text("Log").tag(Tab.log)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(10)

            switch tab {
            case .overview: overview
            case .log: LogView(source: record.id, feed: feed)
            }
        }
    }

    private var overview: some View {
        Form {
            Section {
                header
                if let message = record.state.errorMessage {
                    problem(message)
                } else if record.state == .unresponsive {
                    problem("Its JavaScript has been running for a while without returning.")
                }
            }

            if let manifest = record.manifest {
                permissions(of: manifest)
            }

            Section {
                HStack {
                    Button("Reload") { plugins.reload(record) }
                    Button("Show in Finder") { FileActions.reveal(record.directory) }
                    Button("Open Log File") { FileActions.openLog(for: record.id) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(record.displayName)
                    .font(.title2.bold())
                if let manifest = record.manifest {
                    Text("Version \(manifest.version) · \(manifest.id)")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if let description = manifest.description, !description.isEmpty {
                        Text(description)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                PluginStateLabel(state: record.state)
                    .font(.callout)
            }
            Spacer(minLength: 12)
            Toggle("Enabled", isOn: Binding(
                get: { isEnabled },
                set: { plugins.setEnabled(record.id, $0) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(record.manifest == nil)
            .help(record.manifest == nil ? "Fix manifest.json to enable this plugin" : "Enable or disable this plugin")
        }
    }

    private func problem(_ message: String) -> some View {
        Label {
            Text(message)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: record.state.symbolName)
                .foregroundStyle(record.state.color)
        }
    }

    private func permissions(of manifest: PluginManifest) -> some View {
        let requested = PermissionCatalog.requested(by: manifest)
        return Section(isEnabled ? "This plugin can" : "If enabled, this plugin can") {
            if requested.isEmpty {
                Text("Asks for no permissions. It can only store its own data and write to its log.")
                    .foregroundStyle(.secondary)
            }
            ForEach(requested) { info in
                PluginPermissionRow(info: info, hosts: info.id == "http" ? manifest.hosts ?? [] : nil)
            }
        }
    }
}

struct PluginStateLabel: View {
    let state: PluginRecord.State

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: state.symbolName)
                .imageScale(.small)
                .foregroundStyle(state.color)
            Text(state.label)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PluginPermissionRow: View {
    let info: PermissionInfo
    /// The declared hosts, for the permission that has them.
    let hosts: [String]?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: info.symbolName)
                .font(.title3)
                .frame(width: 26)
                .foregroundStyle(info.kind == .sensitive ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))

            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                    .font(.headline)
                Text(info.explanation)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let hosts {
                    Text(hosts.isEmpty ? "No hosts declared" : hosts.joined(separator: "\n"))
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 8)

            if info.kind == .sensitive {
                Label("Sensitive", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }
}
