import SwiftUI

/// One plugin in the panel. Clicking the tile turns the plugin on or off,
/// like a Control Center tile; the small button in its corner, or the
/// context menu, opens the plugin's window with its settings.
struct PluginTile: View {
    static let size = CGSize(width: 88, height: 90)
    static let iconSize: CGFloat = 28
    /// Symbols need more room around them than pictures.
    private static let symbolSize: CGFloat = 20
    private static let plateSize: CGFloat = 34

    let record: PluginRecord
    let icon: NSImage
    /// Nil when the plugin cannot be enabled.
    let isEnabled: Binding<Bool>?
    let open: () -> Void

    var body: some View {
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 6) {
                plate
                Text(record.displayName)
                    .font(.caption)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(isDimmed ? .secondary : .primary)
            }
            .padding(8)
            .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
            .background(.quaternary.opacity(isDimmed ? 0.35 : 0.8), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(record.state.errorMessage ?? "\(record.displayName): \(record.state.label)")
        .accessibilityLabel(record.displayName)
        .accessibilityValue(record.state.label)
        .contextMenu {
            if let isEnabled {
                Button(isEnabled.wrappedValue ? "Turn Off" : "Turn On", action: toggle)
            }
            Button("Settings…", action: open)
        }
        // Beside the button rather than inside it, so that a click on it is
        // not also a click on the tile.
        .overlay(alignment: .topTrailing) {
            Button(action: open) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(5)
            .help("\(record.displayName) Settings")
            .accessibilityLabel("\(record.displayName) settings")
        }
    }

    /// A folder without a usable manifest cannot be turned on: show why.
    private func toggle() {
        if let isEnabled {
            isEnabled.wrappedValue.toggle()
        } else {
            open()
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    private var isActive: Bool {
        switch record.state {
        case .loading, .running, .unresponsive: true
        case .disabled, .paused, .failed: false
        }
    }

    private var isDimmed: Bool { record.state == .disabled || record.state == .paused }

    private var plate: some View {
        Image(nsImage: icon)
            .resizable()
            .scaledToFit()
            .frame(width: iconExtent, height: iconExtent)
            .foregroundStyle(isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            // An icon.png has its own colors, which the tint does not reach.
            .saturation(isDimmed ? 0 : 1)
            .opacity(isDimmed ? 0.7 : 1)
            .frame(width: Self.plateSize, height: Self.plateSize)
            .background(
                isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: 13))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, record.state == .paused ? .gray : record.state.color)
                        .offset(x: 5, y: 4)
                }
            }
    }

    private var iconExtent: CGFloat { icon.isTemplate ? Self.symbolSize : Self.iconSize }

    private var badge: String? {
        switch record.state {
        case .paused: "pause.circle.fill"
        case .failed, .unresponsive: record.state.symbolName
        case .disabled, .loading, .running: nil
        }
    }
}
