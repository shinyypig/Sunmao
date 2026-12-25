import AppKit
import SwiftUI

/// The settings that concern Sunmao as a whole. The panel under the menu bar
/// icon only switches plugins on and off, so everything else lives here.
struct GeneralView: View {
    let plugins: PluginManager
    let permissions: PermissionsModel
    let login: LoginItemModel

    var body: some View {
        Form {
            Section {
                Picker(L("Language"), selection: Binding(
                    get: { Localization.shared.choice },
                    set: { Localization.shared.choice = $0 }
                )) {
                    Text(L("Same as macOS")).tag(Language?.none)
                    ForEach(Language.allCases, id: \.self) { Text($0.name).tag(Language?.some($0)) }
                }
                Picker(L("Appearance"), selection: Binding(
                    get: { Appearance.shared.choice },
                    set: { Appearance.shared.choice = $0 }
                )) {
                    ForEach(Appearance.Choice.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }

            Section(L("Startup")) {
                Toggle(L("Launch at login"), isOn: Binding(
                    get: { login.isEnabled },
                    set: { login.setEnabled($0) }
                ))
                if let message = login.message {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(L("Open Login Items Settings…")) { LoginItem.openSystemSettings() }
                            .buttonStyle(.link)
                    }
                }
            }

            Section(L("Plugins")) {
                Toggle(isOn: Binding(get: { plugins.isPaused }, set: { plugins.setPaused($0) })) {
                    Text(L("Pause all plugins"))
                    Text(L("Stops every plugin until you turn this off. Which ones are enabled is kept."))
                }
                LabeledContent(L("Plugins folder")) {
                    Button(L("Open")) { FileActions.openPluginsFolder() }
                }
                LabeledContent(L("Read all plugins again from disk")) {
                    Button(L("Reload")) { plugins.reloadAll() }
                }
            }

            Section(L("Permissions")) {
                ForEach(Permission.allCases) { permission in
                    LabeledContent {
                        if permissions.isGranted(permission) {
                            Label(L("Granted"), systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Button(L("Grant…")) { permission.request() }
                            Button(L("Open Settings")) { permission.openSettings() }
                        }
                    } label: {
                        Text(permission.title)
                        Text(permission.reason)
                    }
                }
            }

            Section {
                Button(L("Quit Sunmao")) { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
        .task {
            // Neither of these is announced when it changes outside the app.
            while !Task.isCancelled {
                login.refresh()
                permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
