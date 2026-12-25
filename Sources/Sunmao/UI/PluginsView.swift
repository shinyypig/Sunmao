import AppKit
import Observation
import SwiftUI

/// What the Plugins window is showing.
///
/// A model object rather than `@State`, because `@State` is a macro whose
/// compiler plugin is missing from the Command Line Tools.
@MainActor
@Observable
final class PluginsWindowModel {
    enum Selection: Hashable {
        /// By folder, not id: it stays the same when the manifest breaks or
        /// changes, and is unique even when two folders claim the same id.
        case plugin(URL)
        case general
        case hostLog
        case about
    }

    var selection: Selection?
    var tab = PluginDetailView.Tab.overview
    var hasCopiedDiagnostics = false
    let updates = UpdateCheck()
    let feed = LogFeed()
    let settings = PluginSettingsModel()
    let login = LoginItemModel()
    let install = InstallModel()

    /// Selects the first plugin when nothing is selected or the selected one
    /// is gone.
    func keepSelectionValid(_ folders: [URL]) {
        switch selection {
        case .general, .hostLog, .about:
            break
        case .plugin(let folder) where folders.contains(folder):
            break
        case .plugin, nil:
            selection = folders.first.map(Selection.plugin)
        }
    }
}

struct PluginsView: View {
    typealias Selection = PluginsWindowModel.Selection

    let plugins: PluginManager
    let permissions: PermissionsModel
    @Bindable var model: PluginsWindowModel

    var body: some View {
        NavigationSplitView {
            // One above the other, not the button over the list, whose rows
            // would show through.
            VStack(spacing: 0) {
                List(selection: $model.selection) {
                    Section(L("Plugins")) {
                        ForEach(plugins.records, id: \.folder) { record in
                            PluginRow(record: record, isEnabled: enabledBinding(for: record))
                                .tag(Selection.plugin(record.folder))
                        }
                    }
                    Section("Sunmao") {
                        Label(L("General"), systemImage: "gearshape")
                            .tag(Selection.general)
                        Label(L("Host Log"), systemImage: "text.alignleft")
                            .tag(Selection.hostLog)
                        Label(L("About"), systemImage: "info.circle")
                            .tag(Selection.about)
                    }
                }
                HStack {
                    Button { model.install.present() } label: {
                        Image(systemName: "plus")
                            .frame(width: 24, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help(L("Install a plugin"))
                    .accessibilityLabel(L("Install a plugin"))
                    Spacer()
                }
                .padding(8)
            }
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            // The minimum of 0 matters: a page that does not scroll would
            // otherwise ask for the height its texts need when squeezed to no
            // width, and the split view, sidebar and all, grows out of the
            // window.
            detail
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
        .sheet(isPresented: Bindable(model.install).isPresented) {
            InstallView(plugins: plugins, model: model.install) { record in
                model.selection = .plugin(record.folder)
                model.tab = .overview
            }
        }
        .onChange(of: plugins.records.map(\.folder), initial: true) { _, folders in
            model.keepSelectionValid(folders)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if model.selection == .general {
            GeneralView(plugins: plugins, permissions: permissions, login: model.login)
        } else if model.selection == .about {
            AboutView(plugins: plugins, permissions: permissions, model: model)
        } else if model.selection == .hostLog {
            LogView(source: "host", feed: model.feed)
        } else if let record = selectedRecord {
            PluginDetailView(
                plugins: plugins, record: record, isEnabled: isEnabled(record),
                setEnabled: { setEnabled(record, $0) },
                feed: model.feed, settingsModel: model.settings, tab: $model.tab
            )
        } else if plugins.records.isEmpty {
            NoPluginsView()
        } else {
            ContentUnavailableView(L("No Plugin Selected"), systemImage: "puzzlepiece.extension")
        }
    }

    private var selectedRecord: PluginRecord? {
        plugins.records.first { model.selection == .plugin($0.folder) }
    }

    /// A folder without a usable manifest is never enabled, even if its name
    /// happens to be the id of an enabled plugin.
    private func isEnabled(_ record: PluginRecord) -> Bool {
        record.manifest != nil && plugins.isEnabled(record.id)
    }

    private func enabledBinding(for record: PluginRecord) -> Binding<Bool> {
        let isEnabled = isEnabled(record)
        return Binding(
            get: { isEnabled },
            set: { setEnabled(record, $0) }
        )
    }

    private func setEnabled(_ record: PluginRecord, _ enable: Bool) {
        // Enabling approves what the plugin asks for, so that has to be on
        // screen first; the switch then works.
        if enable, plugins.needsReview(record.id), !isShowingPermissions(of: record) {
            model.selection = .plugin(record.folder)
            model.tab = .overview
            return
        }
        plugins.setEnabled(record.id, enable)
    }

    private func isShowingPermissions(of record: PluginRecord) -> Bool {
        model.selection == .plugin(record.folder)
            && model.tab.available(hasSettings: !(record.manifest?.settings ?? []).isEmpty) == .overview
    }
}

private struct PluginRow: View {
    let record: PluginRecord
    @Binding var isEnabled: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.displayName)
                    .lineLimit(1)
                PluginStateLabel(state: record.state)
                    .font(.caption)
            }
            Spacer(minLength: 4)
            Toggle(L("Enable %@", record.displayName), isOn: $isEnabled)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .disabled(record.manifest == nil)
        }
        .padding(.vertical, 2)
        .help(record.state.errorMessage ?? "")
    }
}

private struct NoPluginsView: View {
    var body: some View {
        ContentUnavailableView {
            Label(L("No Plugins Installed"), systemImage: "puzzlepiece.extension")
        } description: {
            Text(L("Click + below the list to install one."))
        }
    }
}

@MainActor
final class PluginsWindowController {
    private let plugins: PluginManager
    private let permissions: PermissionsModel
    private let model = PluginsWindowModel()
    private var window: NSWindow?
    private var languageObserver: NSObjectProtocol?

    init(plugins: PluginManager, permissions: PermissionsModel) {
        self.plugins = plugins
        self.permissions = permissions
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        window.present()
    }

    /// Shows the window with one plugin selected, on its settings unless
    /// there is something to review first. `id` is a `PluginRecord.id`.
    func show(selecting id: String) {
        if let record = plugins.records.first(where: { $0.id == id }) {
            model.selection = .plugin(record.folder)
            model.tab = .initial(
                hasSettings: !(record.manifest?.settings ?? []).isEmpty,
                needsReview: plugins.needsReview(id),
                state: record.state
            )
        }
        show()
    }

    private func makeWindow() -> NSWindow {
        // The user sizes this window, not its content, down to a minimum.
        // SwiftUI manages that; setting it on the window has no effect.
        let hosting = NSHostingController(
            rootView: PluginsView(plugins: plugins, permissions: permissions, model: model)
                .frame(minWidth: 640, minHeight: 400))
        hosting.sizingOptions = .minSize
        let window = NSWindow(contentViewController: hosting)
        window.title = L("Sunmao Settings")
        languageObserver = NotificationCenter.default.addObserver(
            forName: Localization.didChange, object: nil, queue: .main
        ) { [weak window] _ in MainActor.assumeIsolated { window?.title = L("Sunmao Settings") } }
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 800, height: 560))
        window.center()
        // Restores the last frame, if there is one.
        window.setFrameAutosaveName("Plugins")
        window.whenClosed { [weak self] in
            self?.window = nil
            self?.languageObserver.map(NotificationCenter.default.removeObserver)
        }
        return window
    }
}
