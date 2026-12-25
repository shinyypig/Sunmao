import SwiftUI

/// The panel under the menu bar icon: every plugin as a tile to switch on
/// and off, and one way into the settings. Nothing else, on purpose.
struct PanelView: View {
    let plugins: PluginManager
    let actions: PanelActions

    private enum Layout {
        static let columns = 4
        static let spacing: CGFloat = 6
        static let padding: CGFloat = 14
        static let width = CGFloat(columns) * PluginTile.size.width + CGFloat(columns - 1) * spacing + 2 * padding
        /// Beyond this the tiles scroll. The half row shows that there is more.
        static let visibleRows: CGFloat = 4.5

        static func gridHeight(tiles: Int) -> CGFloat {
            let rows = CGFloat((tiles + columns - 1) / columns)
            // The footer follows directly, so no padding below the tiles.
            return min(rows, visibleRows) * (PluginTile.size.height + spacing) - spacing + padding
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if plugins.records.isEmpty {
                empty
            } else {
                grid
            }
            footer
        }
        .frame(width: Layout.width)
        // Not the popover's translucent material: how that looks depends on
        // what is behind it, and the labels have to be readable on all of it.
        .background { Color(nsColor: .windowBackgroundColor).ignoresSafeArea() }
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
            .padding([.horizontal, .top], Layout.padding)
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
            Label(L("No Plugins Installed"), systemImage: PluginIcon.defaultSymbol)
        } description: {
            Text(L("Install one in the settings."))
        }
        .frame(height: 220)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Spacer()
            Button(action: actions.showSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Settings…"))
            .accessibilityLabel(L("Settings"))
        }
        .padding(.horizontal, Layout.padding - 4)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }
}
