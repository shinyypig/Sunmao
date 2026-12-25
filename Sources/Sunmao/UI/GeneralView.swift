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
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(
                    get: { login.isEnabled },
                    set: { login.setEnabled($0) }
                ))
                if let message = login.message {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Login Items Settings…") { LoginItem.openSystemSettings() }
                            .buttonStyle(.link)
                    }
                }
            }

            Section("Plugins") {
                Toggle(isOn: Binding(get: { plugins.isPaused }, set: { plugins.setPaused($0) })) {
                    Text("Pause all plugins")
                    Text("Stops every plugin until you turn this off. Which ones are enabled is kept.")
                }
                LabeledContent("Plugins folder") {
                    Button("Open") { FileActions.openPluginsFolder() }
                }
                LabeledContent("Read all plugins again from disk") {
                    Button("Reload") { plugins.reloadAll() }
                }
            }

            Section("Permissions") {
                ForEach(Permission.allCases) { permission in
                    LabeledContent {
                        if permissions.isGranted(permission) {
                            Label("Granted", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Button("Grant…") { permission.request() }
                            Button("Open Settings") { permission.openSettings() }
                        }
                    } label: {
                        Text(permission.title)
                        Text(permission.reason)
                    }
                }
            }

            Section {
                Button("Quit Sunmao") { NSApp.terminate(nil) }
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
