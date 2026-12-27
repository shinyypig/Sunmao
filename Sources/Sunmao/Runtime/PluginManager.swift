import Foundation
import Observation

/// A plugin folder found on disk, and what the host is doing with it.
struct PluginRecord: Identifiable {
    enum State: Equatable {
        case disabled
        /// Enabled, but not loaded while all plugins are paused.
        case paused
        case loading
        case running
        /// Its JavaScript has been running without returning for a while.
        case unresponsive
        case failed(String)
    }

    /// The manifest id, or `folder:<folder name>` when the manifest cannot be
    /// read or its id is already taken.
    let id: String
    /// The entry inside the Plugins folder (may be a symlink).
    let folder: URL
    /// The real folder, symlinks resolved.
    let directory: URL
    /// Nil when manifest.json is missing or invalid; `state` says why.
    let manifest: PluginManifest?
    var state: State

    /// Whether the entry only points to a folder kept elsewhere.
    var isLink: Bool {
        (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }

    var displayName: String { manifest?.name ?? folder.lastPathComponent }
}

/// Finds plugins, loads the enabled ones, and reloads them when their files
/// change.
@MainActor
@Observable
final class PluginManager {
    private(set) var records: [PluginRecord] = []

    @ObservationIgnored private var runtimes: [String: PluginRuntime] = [:]
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private var watchedPaths: [String] = []

    private static let enabledKey = "enabledPlugins"

    private var enabled: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.enabledKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.enabledKey) }
    }

    func start() {
        Paths.ensureDirectories()
        LogStore.shared.log("host", .info, "Sunmao started, plugins folder: \(Paths.plugins.path)")
        rescan()
    }

    /// While paused no plugin is loaded. Which plugins are enabled is kept,
    /// and they all load again when the pause ends.
    private(set) var isPaused = UserDefaults.standard.bool(forKey: "paused")

    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        UserDefaults.standard.set(paused, forKey: "paused")
        LogStore.shared.log("host", .info, paused ? "all plugins paused" : "plugins resumed")
        if paused {
            for id in Array(runtimes.keys) { unload(id) }
        }
        rescan()
    }

    func isEnabled(_ id: String) -> Bool {
        enabled.contains(id)
    }

    /// A newly found plugin starts disabled: the user enables it after
    /// looking at the permissions it asks for.
    func setEnabled(_ id: String, _ isEnabled: Bool) {
        if isEnabled {
            // Enabling is the user's approval of what the manifest asks for
            // right now. Asking for more later needs a new approval.
            // Approve the manifest the user was shown, not the file as it is
            // now: if it changed in between, loading finds the difference
            // and refuses.
            if let record = records.first(where: { $0.id == id }), let manifest = record.manifest {
                approved[id] = PluginManager.grants(of: manifest).sorted()
                approvedFolders[id] = record.folder.lastPathComponent
            }
            enabled.insert(id)
            load(id)
        } else {
            enabled.remove(id)
            unload(id)
            setState(id, .disabled)
        }
    }

    /// Loads an enabled plugin afresh. Unlike enabling, this approves nothing.
    func reload(_ id: String) {
        let loaded = rescan()
        if isEnabled(id), !loaded.contains(id) { load(id) }
    }

    /// True when enabling the plugin would grant it something the user has
    /// not approved before, so the permissions should be shown first.
    func needsReview(_ id: String) -> Bool {
        guard let record = records.first(where: { $0.id == id }), let manifest = record.manifest else { return false }
        return approvedFolders[id] != record.folder.lastPathComponent
            || !PluginManager.grants(of: manifest).isSubset(of: approvedGrants(id))
    }

    /// What the user approved, with the lesser permissions that are part of it.
    private func approvedGrants(_ id: String) -> Set<String> {
        var grants = Set(approved[id] ?? [])
        for module in ModuleRegistry.all {
            if let permission = module.permission, let lesser = module.lesserPermission, grants.contains(permission) {
                grants.insert(lesser)
            }
        }
        return grants
    }

    /// Everything a manifest asks for: permissions, hosts as `host:<name>`,
    /// addresses of apps as `link:<address>`, and Bluetooth services as
    /// `bluetooth:<UUID>`.
    private static func grants(of manifest: PluginManifest) -> Set<String> {
        manifest.grantedPermissions
            .union((manifest.hosts ?? []).map { "host:" + $0.lowercased() })
            .union((manifest.links ?? []).map { "link:" + $0 })
            .union((manifest.bluetooth ?? []).map { "bluetooth:" + $0.lowercased() })
    }

    private static let approvedKey = "approvedGrants"

    private var approved: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: Self.approvedKey) as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.approvedKey) }
    }

    /// The entry in the Plugins folder each approval was given to. Anybody can
    /// write any id into a manifest; the approval is not for them.
    private var approvedFolders: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "approvedFolders") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "approvedFolders") }
    }

    /// Takes back everything the user allowed a plugin.
    private func forgetApproval(_ id: String) {
        enabled.remove(id)
        approved[id] = nil
        approvedFolders[id] = nil
    }

    /// A plugin whose entry is gone was removed by hand. Another one with the
    /// same id must neither run by itself nor find the old one's passwords.
    private func forgetRemoved(present: Set<String>) {
        for (id, folder) in approvedFolders where !present.contains(folder) {
            LogStore.shared.log("host", .info, "\(id) was removed from the plugins folder")
            unload(id)
            forgetApproval(id)
            SettingsStore.shared.forgetSecrets(plugin: id)
        }
    }

    func reloadAll() {
        let loaded = rescan()
        for record in records where isEnabled(record.id) && !loaded.contains(record.id) {
            load(record.id)
        }
    }

    // MARK: Installing and removing

    /// How a folder is disposed of. Replaced in tests.
    @ObservationIgnored var discard: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }

    func installed(_ id: String) -> PluginRecord? {
        rescan()
        return records.first { $0.id == id && $0.manifest != nil }
    }

    /// Puts a prepared plugin into the Plugins folder, in place of one with
    /// the same id. It is always off afterwards, even if a plugin with that
    /// id was approved before: the same id may be somebody else's plugin.
    func install(_ candidate: PluginInstaller.Candidate) throws -> PluginRecord {
        Paths.ensureDirectories()
        let id = candidate.manifest.id
        let old = installed(id)
        forgetApproval(id)
        unload(id)
        if let old, Self.takesSecretsElsewhere(candidate.manifest, from: old) {
            SettingsStore.shared.forgetSecrets(plugin: id)
        }
        if let old {
            do {
                try dispose(of: old)
            } catch {
                // It is off by now, and has to show as that.
                rescan()
                throw error
            }
        }

        // The name can be taken by a folder whose manifest says otherwise.
        var destination = Paths.plugins.appendingPathComponent(id, isDirectory: true)
        var number = 2
        while (try? FileManager.default.attributesOfItem(atPath: destination.path)) != nil {
            destination = Paths.plugins.appendingPathComponent("\(id)-\(number)", isDirectory: true)
            number += 1
        }
        try FileManager.default.moveItem(at: candidate.folder, to: destination)
        LogStore.shared.log("host", .info, "installed \(id) \(candidate.manifest.version)")

        guard let record = installed(id) else { throw PluginError(L("The plugin could not be read after installing it")) }
        return record
    }

    /// Saved passwords were entered for the hosts, apps and devices the old version could reach.
    /// One that reaches others gets none of them.
    static func takesSecretsElsewhere(_ new: PluginManifest, from old: PluginRecord) -> Bool {
        let targets = { (manifest: PluginManifest?) in
            Set((manifest?.hosts ?? []).map { $0.lowercased() } + (manifest?.links ?? [])
                + (manifest?.bluetooth ?? []).map { $0.lowercased() })
        }
        return !targets(new).isSubset(of: targets(old.manifest))
    }

    /// Removes a plugin with everything Sunmao keeps for it: settings, data,
    /// log, and that it was enabled and approved.
    func remove(_ record: PluginRecord) throws {
        try dispose(of: record)
        LogStore.shared.log("host", .info, "removed \(record.id)")
        // Without a usable manifest it is not known whose data to delete.
        if record.manifest != nil {
            let id = record.id
            forgetApproval(id)
            let forget = {
                SettingsStore.shared.forget(plugin: id)
                try? FileManager.default.removeItem(at: Paths.data.appendingPathComponent(id, isDirectory: true))
                LogStore.shared.forget(id)
            }
            // Only once it has stopped, or it could write its data back.
            if let runtime = runtimes.removeValue(forKey: id) {
                runtime.stop(completion: forget)
            } else {
                forget()
            }
        }
        rescan()
    }

    /// A linked folder belongs to someone's work elsewhere: only the link goes.
    private func dispose(of record: PluginRecord) throws {
        if record.isLink {
            try FileManager.default.removeItem(at: record.folder)
        } else {
            try discard(record.folder)
        }
    }

    // MARK: Scanning

    /// Re-reads the Plugins folder. Loads enabled plugins that are not
    /// running yet and unloads the ones whose folder went away. One that failed
    /// is not tried again by this alone. Returns the ids of those it loaded.
    @discardableResult
    func rescan() -> Set<String> {
        // Ids can repeat here: a folder with a broken manifest is known by
        // its folder name, which may equal another plugin's manifest id.
        let previous = Dictionary(
            records.filter { $0.manifest != nil }.map { ($0.id, $0.state) },
            uniquingKeysWith: { first, _ in first }
        )
        var found: [PluginRecord] = []
        var seen: Set<String> = []

        // Not readable at all is not the same as empty.
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: Paths.plugins, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }
        forgetRemoved(present: Set(entries.map(\.lastPathComponent)))

        // Approved ones first, so that a newcomer cannot take over their id.
        let trusted = Set(approvedFolders.values)
        let sorted = entries.sorted { a, b in
            let (a, b) = (a.lastPathComponent, b.lastPathComponent)
            return trusted.contains(a) != trusted.contains(b) ? trusted.contains(a) : a < b
        }
        for folder in sorted {
            let directory = folder.resolvingSymlinksInPath()
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else { continue }

            do {
                let manifest = try PluginManifest.load(from: directory)
                guard seen.insert(manifest.id).inserted else {
                    found.append(PluginRecord(
                        id: unusableID(folder), folder: folder, directory: directory, manifest: nil,
                        state: .failed("another plugin already uses the id \"\(manifest.id)\"")
                    ))
                    continue
                }
                let state = previous[manifest.id] ?? .disabled
                // A disabled plugin keeps a failure message: it says why the
                // host disabled it.
                var kept = PluginRecord.State.disabled
                if case .failed = state { kept = state }
                found.append(PluginRecord(
                    id: manifest.id, folder: folder, directory: directory, manifest: manifest,
                    state: isEnabled(manifest.id) ? (isPaused ? .paused : state) : kept
                ))
            } catch {
                found.append(PluginRecord(
                    id: unusableID(folder), folder: folder, directory: directory, manifest: nil,
                    state: .failed(error.localizedDescription)
                ))
            }
        }

        // Approved before the folder was part of it: it is this one.
        for record in found where record.manifest != nil && approved[record.id] != nil && approvedFolders[record.id] == nil {
            approvedFolders[record.id] = record.folder.lastPathComponent
        }
        records = found.sorted { $0.folder.lastPathComponent < $1.folder.lastPathComponent }

        let loadable = Set(found.filter { $0.manifest != nil }.map(\.id))
        for id in runtimes.keys where !loadable.contains(id) {
            unload(id)
        }
        var loaded: Set<String> = []
        for record in found
        where !isPaused && record.manifest != nil && isEnabled(record.id) && runtimes[record.id] == nil {
            if case .failed = record.state { continue }
            loaded.insert(record.id)
            load(record.id)
        }

        updateWatcher()
        return loaded
    }

    /// The id of a folder that has no usable manifest. The colon keeps it
    /// apart from every manifest id, which cannot contain one.
    private func unusableID(_ folder: URL) -> String {
        "folder:" + folder.lastPathComponent
    }

    private func updateWatcher() {
        // FSEvents does not follow symlinks, so watch their targets too.
        var paths = [Paths.plugins.path]
        for record in records where !record.directory.path.hasPrefix(Paths.plugins.path + "/") {
            paths.append(record.directory.path)
        }
        guard paths != watchedPaths else { return }
        watchedPaths = paths
        watcher = FileWatcher(paths: paths) { [weak self] changed in
            MainActor.assumeIsolated { self?.filesChanged(changed) }
        }
    }

    private func filesChanged(_ paths: [String]) {
        // Finder and git write files of their own, which are no change of the
        // plugin. And FSEvents says /private/tmp where others say /tmp.
        let paths = paths.filter { !($0 as NSString).lastPathComponent.hasPrefix(".") && !$0.contains("/.git/") }
            .flatMap { $0.hasPrefix("/private/") ? [$0, String($0.dropFirst(8))] : [$0] }
        guard !paths.isEmpty else { return }
        let before = records
        let changed = Set(before.filter { record in
            paths.contains { path in
                path.hasPrefix(record.directory.path + "/") || path.hasPrefix(record.folder.path + "/")
            }
        }.map(\.id))

        let loaded = rescan()

        for id in changed where !loaded.contains(id) && isEnabled(id) && records.contains(where: { $0.id == id && $0.manifest != nil }) {
            LogStore.shared.log(id, .info, "files changed, reloading")
            load(id)
        }
    }

    // MARK: Loading

    private func load(_ id: String) {
        let old = runtimes.removeValue(forKey: id)
        // Whatever way this ends, the old one has to go.
        var isStopping = false
        defer { if !isStopping { old?.stop() } }
        guard !isPaused else {
            setState(id, .paused)
            return
        }
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let record = records[index]

        // Read the manifest again: it may be what changed.
        let manifest: PluginManifest
        do {
            manifest = try PluginManifest.load(from: record.directory)
        } catch {
            records[index].state = .failed(error.localizedDescription)
            LogStore.shared.log(id, .error, error.localizedDescription)
            return
        }
        guard manifest.id == id else {
            // The id itself changed; a rescan will pick it up as a new plugin.
            rescan()
            return
        }

        // A plugin that edits its own manifest, or an update that widens it,
        // must not gain access without the user seeing it.
        let added = PluginManager.grants(of: manifest).subtracting(approvedGrants(id)).sorted()
        guard approvedFolders[id] == record.folder.lastPathComponent else {
            enabled.remove(id)
            setState(id, .disabled)
            return
        }
        guard added.isEmpty else {
            enabled.remove(id)
            let list = added.map { $0.hasPrefix("host:") ? "host " + $0.dropFirst(5) : $0 }.joined(separator: ", ")
            let message = L("Disabled: it now asks for more than you approved (%@). Review it and enable it again.", list)
            records[index] = PluginRecord(
                id: id, folder: record.folder, directory: record.directory, manifest: manifest,
                state: .failed(message)
            )
            LogStore.shared.log(id, .error, message)
            return
        }

        let runtime = PluginRuntime(manifest: manifest, directory: record.directory)
        runtimes[id] = runtime
        records[index] = PluginRecord(
            id: id, folder: record.folder, directory: record.directory, manifest: manifest, state: .loading
        )
        LogStore.shared.log(id, .info, "loading \(manifest.name) \(manifest.version)")

        runtime.context.responsivenessChanged = { [weak self, weak runtime] isResponsive in
            DispatchQueue.main.async {
                guard let self, let runtime, self.runtimes[id] === runtime else { return }
                self.responsivenessChanged(id, isResponsive)
            }
        }
        runtime.context.isHopeless = { [weak self, weak runtime] in
            DispatchQueue.main.async {
                guard let self, let runtime, self.runtimes[id] === runtime else { return }
                self.unload(id)
                self.setState(id, .failed(L("Stopped: it kept running without returning.")))
            }
        }
        let start: @MainActor @Sendable () -> Void = { [weak self, weak runtime] in
            guard let self, let runtime, self.runtimes[id] === runtime else { return }
            self.start(runtime, id)
        }
        // One after the other: the old one may still be writing what the new
        // one is about to read.
        if let old {
            isStopping = true
            old.stop { DispatchQueue.main.async(execute: start) }
        } else {
            start()
        }
    }

    private func start(_ runtime: PluginRuntime, _ id: String) {
        runtime.start { [weak self, weak runtime] error in
            MainActor.assumeIsolated {
                guard let self, let runtime, self.runtimes[id] === runtime else { return }
                if let error {
                    self.unload(id)
                    self.setState(id, .failed(error))
                } else {
                    self.setState(id, .running)
                }
            }
        }
    }

    /// Before quitting: lets the plugins let go of what they hold, such as
    /// pressed keys. Waits for them, but not for long.
    func stopAll() {
        let group = DispatchGroup()
        for runtime in runtimes.values {
            group.enter()
            runtime.stop { group.leave() }
        }
        runtimes.removeAll()
        _ = group.wait(timeout: .now() + 0.5)
    }

    private func unload(_ id: String) {
        runtimes.removeValue(forKey: id)?.stop()
    }

    private func setState(_ id: String, _ state: PluginRecord.State) {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].state != state else { return }
        records[index].state = state
    }

    private func responsivenessChanged(_ id: String, _ isResponsive: Bool) {
        if isResponsive {
            guard records.first(where: { $0.id == id })?.state == .unresponsive else { return }
            LogStore.shared.log(id, .info, "plugin is responding again")
            setState(id, .running)
        } else {
            LogStore.shared.log(
                id, .error, "plugin is not responding: its JavaScript has been running for over 3 seconds")
            setState(id, .unresponsive)
        }
    }
}
