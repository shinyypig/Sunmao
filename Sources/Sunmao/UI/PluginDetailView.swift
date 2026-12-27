import SwiftUI

/// Everything about one plugin: what it is, what it may do, how it is doing.
struct PluginDetailView: View {
    enum Tab {
        case settings, overview, log

        /// The tab to open a plugin on: its settings, unless there are none
        /// or something on the overview has to be seen first.
        static func initial(hasSettings: Bool, needsReview: Bool, state: PluginRecord.State) -> Tab {
            hasSettings && !needsReview && state.errorMessage == nil ? .settings : .overview
        }

        /// The tab to show while `self` is chosen. The choice itself is kept
        /// for the next plugin that has settings.
        func available(hasSettings: Bool) -> Tab {
            self == .settings && !hasSettings ? .overview : self
        }
    }

    let plugins: PluginManager
    let record: PluginRecord
    let isEnabled: Bool
    let setEnabled: (Bool) -> Void
    let feed: LogFeed
    let settingsModel: PluginSettingsModel
    @Binding var tab: Tab

    private var settings: [SettingDefinition] { record.manifest?.settings ?? [] }
    private var shownTab: Tab { tab.available(hasSettings: !settings.isEmpty) }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding([.horizontal, .top], 20)

            Picker(L("View"), selection: Binding(get: { shownTab }, set: { tab = $0 })) {
                if !settings.isEmpty {
                    Text(L("Settings")).tag(Tab.settings)
                }
                Text(L("Overview")).tag(Tab.overview)
                Text(L("Log")).tag(Tab.log)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(10)

            switch shownTab {
            case .settings: PluginSettingsView(pluginID: record.id, settings: settings, model: settingsModel)
            case .overview: overview
            case .log: LogView(source: record.id, feed: feed)
            }
        }
    }

    private var overview: some View {
        Form {
            Section {
                about
                if let message = record.state.errorMessage {
                    problem(message)
                } else if record.state == .unresponsive {
                    problem(L("Its JavaScript has been running for a while without returning."))
                } else if record.state == .paused {
                    paused
                }
            }

            if let manifest = record.manifest {
                permissions(of: manifest)
            }

            Section {
                HStack {
                    Button(L("Reload")) { plugins.reload(record) }
                    Button(L("Show in Finder")) { FileActions.reveal(record.directory) }
                    Button(L("Open Log File")) { FileActions.openLog(for: record.id) }
                    Spacer()
                    Button(L("Remove…"), role: .destructive) { PluginRemoval.confirm(record, in: plugins) }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Above the tabs, so that it is clear whose settings or log this is.
    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: pluginIconImage(for: record, size: 40))
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.displayName)
                    .font(.title2.bold())
                    .lineLimit(1)
                PluginStateLabel(state: record.state)
                    .font(.callout)
            }
            Spacer(minLength: 12)
            Toggle(L("Enabled"), isOn: Binding(
                get: { isEnabled },
                set: { setEnabled($0) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(record.manifest == nil)
            .help(record.manifest == nil ? L("Fix manifest.json to enable this plugin") : L("Enable or disable this plugin"))
        }
    }

    @ViewBuilder
    private var about: some View {
        if let manifest = record.manifest {
            VStack(alignment: .leading, spacing: 4) {
                if let description = manifest.description, !description.isEmpty {
                    Text(description)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(([L("Version %@", manifest.version), manifest.id] + [manifest.author].compactMap { $0 })
                    .joined(separator: " · "))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if let homepage = manifest.homepage.flatMap(URL.init), homepage.scheme == "https" {
                    // The address itself, so that it is clear where it leads.
                    Link(homepage.absoluteString, destination: homepage)
                }
            }
        }
    }

    private var paused: some View {
        HStack {
            Label(L("All plugins are paused. This one starts again when you resume them."),
                  systemImage: record.state.symbolName)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(L("Resume All")) { plugins.setPaused(false) }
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

    /// With the addresses of apps, and Bluetooth services. Listed once, under the permission that uses them.
    private func hosts(for permission: String, in manifest: PluginManifest) -> [String]? {
        let hosts = manifest.hosts ?? []
        switch permission {
        case "http": return hosts
        case "bluetooth": return manifest.bluetooth.map { $0.map { $0.lowercased() } }
        case "apps":
            let targets = (manifest.links ?? []) + (manifest.grantedPermissions.contains("http") ? [] : hosts)
            return targets.isEmpty ? nil : targets
        default: return nil
        }
    }

    private func permissions(of manifest: PluginManifest) -> some View {
        let requested = PermissionCatalog.requested(by: manifest)
        return Section(isEnabled ? L("This plugin can") : L("If enabled, this plugin can")) {
            if requested.isEmpty {
                Text(L("Asks for no permissions. It can only store its own data and write to its log."))
                    .foregroundStyle(.secondary)
            }
            ForEach(requested) { info in
                PluginPermissionRow(info: info, hosts: hosts(for: info.id, in: manifest))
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
    /// The declared hosts and addresses of apps, for the permission that has them.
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
                    Text(hosts.isEmpty ? L("No hosts declared") : hosts.joined(separator: "\n"))
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 8)

            if info.kind == .sensitive {
                Label(L("Sensitive"), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }
}
