import SwiftUI

/// The panel under the menu bar icon: every plugin as a tile, and the few
/// things that concern all of them.
struct PanelView: View {
    let plugins: PluginManager
    let permissions: PermissionsModel
    let model: PanelModel
    let actions: PanelActions

    private enum Layout {
        static let columns = 4
        static let spacing: CGFloat = 8
        static let padding: CGFloat = 14
        static let width = CGFloat(columns) * PluginTile.size.width + CGFloat(columns - 1) * spacing + 2 * padding
        /// Beyond this the tiles scroll. The half row shows that there is more.
        static let visibleRows: CGFloat = 4.5

        static func gridHeight(tiles: Int) -> CGFloat {
            let rows = CGFloat((tiles + columns - 1) / columns)
            return min(rows, visibleRows) * (PluginTile.size.height + spacing) - spacing + 2 * padding
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if plugins.records.isEmpty {
                empty
            } else {
                grid
            }
            Divider()
            footer
            if let message = model.loginMessage {
                loginProblem(message)
            }
        }
        .frame(width: Layout.width)
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text("Sunmao")
                .font(.headline)
            Spacer()
            Toggle("Pause All", isOn: Binding(
                get: { plugins.isPaused },
                set: { plugins.setPaused($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help("Stops every plugin until you turn this off. Which ones are enabled is kept.")
        }
        .padding(.horizontal, Layout.padding)
        .padding(.vertical, 10)
    }

    // MARK: Plugins

    private var grid: some View {
        ScrollView {
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.fixed(PluginTile.size.width), spacing: Layout.spacing),
                    count: Layout.columns
                ),
                alignment: .leading,
                spacing: Layout.spacing
            ) {
                // By folder, because two folders can claim the same id.
                ForEach(plugins.records, id: \.folder) { record in
                    PluginTile(
                        record: record,
                        icon: PluginIcon.image(for: record, size: PluginTile.iconSize),
                        isEnabled: enabledBinding(for: record),
                        open: { actions.showPlugin(record.id) }
                    )
                }
            }
            .padding(Layout.padding)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: Layout.gridHeight(tiles: plugins.records.count))
    }

    /// Nil for a folder without a usable manifest, which cannot be enabled.
    private func enabledBinding(for record: PluginRecord) -> Binding<Bool>? {
        guard record.manifest != nil else { return nil }
        // Read here, so that a tile is redrawn when it changes.
        let isEnabled = plugins.isEnabled(record.id)
        return Binding(
            get: { isEnabled },
            set: { enable in
                if enable, plugins.needsReview(record.id) {
                    // Enabling grants what the plugin asks for, so show
                    // that first.
                    actions.showPlugin(record.id)
                } else {
                    plugins.setEnabled(record.id, enable)
                }
            }
        )
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No Plugins Installed", systemImage: PluginIcon.defaultSymbol)
        } description: {
            Text("Put each plugin’s folder in the Plugins folder. It appears here right away.")
        } actions: {
            Button("Open Plugins Folder", action: actions.openPluginsFolder)
        }
        .frame(height: 220)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 4) {
            FooterButton(title: "Plugins…", symbol: "macwindow", action: actions.showPlugins)
            permissionsButton
            FooterButton(title: "Open Plugins Folder", symbol: "folder", action: actions.openPluginsFolder)
            FooterButton(title: "Reload Plugins", symbol: "arrow.clockwise") { plugins.reloadAll() }
            Spacer()
            Toggle("Launch at Login", isOn: Binding(
                get: { model.launchesAtLogin },
                set: { model.setLaunchesAtLogin($0) }
            ))
            .toggleStyle(.checkbox)
            .controlSize(.small)
            Spacer()
            FooterButton(title: "Quit Sunmao", symbol: "power") { NSApp.terminate(nil) }
        }
        .padding(.horizontal, Layout.padding - 6)
        .padding(.vertical, 8)
    }

    private var permissionsButton: some View {
        let missing = permissions.missing.count
        return FooterButton(
            title: missing == 0 ? "Permissions…" : "Permissions… (\(missing) missing)",
            symbol: "lock.shield",
            action: actions.showPermissions
        )
        .overlay(alignment: .topTrailing) {
            if missing > 0 {
                Text("\(missing)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 13, height: 13)
                    .background(.red, in: Circle())
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func loginProblem(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Login Items Settings…", action: actions.openLoginItems)
                .buttonStyle(.link)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Layout.padding)
        .padding(.bottom, 12)
    }
}

/// An icon with its name as the tooltip and for VoiceOver.
private struct FooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
    }
}
