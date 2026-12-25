import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class InstallModel {
    var isPresented = false
    var address = ""
    private(set) var isWorking = false
    private(set) var problem: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Closes the sheet and stops a download that is still going on.
    func cancel() {
        task?.cancel()
        task = nil
        isWorking = false
        isPresented = false
    }

    func present() {
        address = ""
        problem = nil
        isPresented = true
    }

    func installFromGitHub(into plugins: PluginManager, done: @escaping (PluginRecord) -> Void) {
        let text = address
        run(plugins, done) { try await PluginInstaller.prepare(PluginInstaller.parse(text)) }
    }

    func chooseFolder(into plugins: PluginManager, done: @escaping (PluginRecord) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = L("Choose a plugin’s folder, the one with manifest.json in it.")
        panel.prompt = L("Install")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        run(plugins, done) { try await PluginInstaller.prepare(folder: folder) }
    }

    private func run(
        _ plugins: PluginManager, _ done: @escaping (PluginRecord) -> Void,
        _ prepare: @escaping () async throws -> PluginInstaller.Candidate
    ) {
        guard !isWorking else { return }
        isWorking = true
        problem = nil
        task = Task { @MainActor in
            do {
                let candidate = try await prepare()
                defer { candidate.cleanUp() }
                guard !Task.isCancelled else { return }
                isWorking = false
                if let installed = plugins.installed(candidate.manifest.id),
                   !Self.confirmReplacing(installed, with: candidate.manifest) { return }
                let record = try plugins.install(candidate)
                isPresented = false
                done(record)
            } catch {
                guard !Task.isCancelled else { return }
                isWorking = false
                problem = error.localizedDescription
            }
        }
    }

    private static func confirmReplacing(_ old: PluginRecord, with new: PluginManifest) -> Bool {
        let alert = NSAlert()
        alert.messageText = L("Replace “%@”?", old.displayName)
        alert.informativeText = L(
            "A plugin with the id %@ is already installed: version %@. Replacing it with “%@” %@ keeps its settings and data. It stays off until you have reviewed it and enable it again.",
            new.id, old.manifest?.version ?? "?", new.name, new.version)
        if PluginManager.takesSecretsElsewhere(new, from: old) {
            alert.informativeText += "\n\n" + L("It uses other network addresses than before, so passwords and keys saved for it are deleted.")
        }
        alert.addButton(withTitle: L("Replace"))
        alert.addButton(withTitle: L("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// The sheet behind the + under the list of plugins.
struct InstallView: View {
    let plugins: PluginManager
    @Bindable var model: InstallModel
    let done: (PluginRecord) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Install a Plugin"))
                    .font(.headline)
                Text(L("It stays off until you have seen what it asks for and enable it."))
                    .foregroundStyle(.secondary)
            }

            HStack {
                TextField(L("GitHub address"), text: $model.address, prompt: Text("https://github.com/owner/repository"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(install)
                Button(L("Install"), action: install)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .disabled(model.isWorking)

            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            HStack {
                Button(L("Choose Folder…")) { model.chooseFolder(into: plugins, done: done) }
                    .disabled(model.isWorking)
                Spacer()
                if model.isWorking { ProgressView().controlSize(.small) }
                Button(L("Cancel"), role: .cancel) { model.cancel() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func install() { model.installFromGitHub(into: plugins, done: done) }
}

/// Asks before removing a plugin, and says what goes with it.
@MainActor
enum PluginRemoval {
    static func confirm(_ record: PluginRecord, in plugins: PluginManager) {
        let alert = NSAlert()
        alert.messageText = L("Remove “%@”?", record.displayName)
        let folder = record.isLink
            ? L("This removes the link in the Plugins folder. The original at %@ is not touched.", (record.directory.path as NSString).abbreviatingWithTildeInPath)
            : L("Its folder is moved to the Trash.")
        let data = record.manifest == nil
            ? ""
            : "\n\n" + L("Its settings, stored data and log are deleted and cannot be recovered.")
        alert.informativeText = folder + data
        alert.addButton(withTitle: L("Remove")).hasDestructiveAction = true
        alert.addButton(withTitle: L("Cancel"))
        let remove = { (response: NSApplication.ModalResponse) in
            guard response == .alertFirstButtonReturn else { return }
            do {
                try plugins.remove(record)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
        // Not simply the key window: that can be an overlay of a plugin.
        if let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }) {
            alert.beginSheetModal(for: window, completionHandler: remove)
        } else {
            remove(alert.runModal())
        }
    }
}
