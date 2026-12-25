import AppKit

/// The icon shown in a plugin's window header: the same one as on its tile
/// in the panel.
@MainActor
func pluginIconImage(for record: PluginRecord, size: CGFloat) -> NSImage {
    PluginIcon.image(for: record, size: size)
}
