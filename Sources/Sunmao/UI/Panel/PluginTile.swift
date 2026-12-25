import SwiftUI

/// One plugin in the panel: a round button with the plugin's icon and its
/// name underneath, as in Control Center. Clicking turns the plugin on or
/// off; a filled, tinted circle means on. Everything else about a plugin is
/// in the settings window.
struct PluginTile: View {
    static let size = CGSize(width: 78, height: 88)
    /// The size an `icon.png` is drawn at.
    static let iconSize: CGFloat = 26
    /// Symbols carry their own margins and look right a little smaller.
    private static let symbolSize: CGFloat = 21
    private static let circleSize: CGFloat = 46

    let record: PluginRecord
    let icon: NSImage
    /// Nil when the plugin cannot be enabled.
    let isEnabled: Binding<Bool>?
    let open: () -> Void

    var body: some View {
        Button(action: toggle) {
            VStack(spacing: 6) {
                circle
                Text(record.displayName)
                    .font(.system(size: 11))
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
                    // Explicit label colors: the hierarchical styles come out
                    // wrong on the popover's translucent background.
                    .foregroundStyle(Color(nsColor: isOn ? .labelColor : .secondaryLabelColor))
                    .frame(maxWidth: .infinity)
            }
            .padding(.top, 4)
            .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .help(record.state.errorMessage ?? "\(record.displayName): \(record.state.label)")
        .accessibilityLabel(record.displayName)
        .accessibilityValue(record.state.label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// One that failed, or a folder without a usable manifest, shows why
    /// instead: turning it off would only hide that.
    private func toggle() {
        if let isEnabled, !(isEnabled.wrappedValue && record.state.errorMessage != nil) {
            isEnabled.wrappedValue.toggle()
        } else {
            open()
        }
    }

    /// Whether it is switched on, also while it is paused, so that a click
    /// always does the opposite of what the tile shows.
    private var isOn: Bool { isEnabled?.wrappedValue == true && record.state.errorMessage == nil }
    private var isPaused: Bool { record.state == .paused }

    private var circle: some View {
        Circle()
            .fill(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(nsColor: .labelColor).opacity(0.1)))
            .frame(width: Self.circleSize, height: Self.circleSize)
            .opacity(isPaused ? 0.45 : 1)
            .overlay {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: iconExtent, height: iconExtent)
                    .foregroundStyle(isOn ? Color.white : Color(nsColor: .labelColor).opacity(0.75))
                    // An icon.png has its own colors, which the tint does not reach.
                    .saturation(isOn || icon.isTemplate ? 1 : 0)
                    .opacity(isOn || icon.isTemplate ? 1 : 0.7)
            }
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: 14))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, record.state == .paused ? .gray : record.state.color)
                        .offset(x: 3, y: 3)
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

/// Gives a tile the small press-in of a Control Center button.
private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
