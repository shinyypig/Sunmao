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
        panel.message = "Choose a plugin’s folder, the one with manifest.json in it."
        panel.prompt = "Install"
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
        alert.messageText = "Replace “\(old.displayName)”?"
        alert.informativeText = """
            A plugin with the id \(new.id) is already installed: version \(old.manifest?.version ?? "?"). \
            Replacing it with “\(new.name)” \(new.version) keeps its settings and data. It stays off until \
            you have reviewed it and enable it again.
            """
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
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
                Text("Install a Plugin")
                    .font(.headline)
                Text("It stays off until you have seen what it asks for and enable it.")
                    .foregroundStyle(.secondary)
            }

            HStack {
                TextField("GitHub address", text: $model.address, prompt: Text("https://github.com/owner/repository"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(install)
                Button("Install", action: install)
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
                Button("Choose Folder…") { model.chooseFolder(into: plugins, done: done) }
                    .disabled(model.isWorking)
                Spacer()
                if model.isWorking { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { model.cancel() }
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
        alert.messageText = "Remove “\(record.displayName)”?"
        let folder = record.isLink
            ? "This removes the link in the Plugins folder. The original at \((record.directory.path as NSString).abbreviatingWithTildeInPath) is not touched."
            : "Its folder is moved to the Trash."
        let data = record.manifest == nil
            ? ""
            : " Its settings, stored data and log are deleted and cannot be recovered."
        alert.informativeText = folder + data
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            try plugins.remove(record)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
