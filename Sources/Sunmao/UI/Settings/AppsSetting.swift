import AppKit
import Observation
import SwiftUI

/// An app on this Mac that can be chosen in a setting of the type `apps`.
struct InstalledApp: Identifiable, Sendable {
    /// The bundle id.
    let id: String
    let name: String
    let url: URL

    init?(url: URL) {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        // Those of macOS without a Dock icon only start something else.
        let isHelper = ["LSUIElement", "LSBackgroundOnly"].contains {
            (bundle.object(forInfoDictionaryKey: $0) as? NSString)?.boolValue
                ?? (bundle.object(forInfoDictionaryKey: $0) as? NSNumber)?.boolValue ?? false
        }
        if isHelper, id.hasPrefix("com.apple.") { return nil }
        self.id = id
        self.url = url
        let name = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.lastPathComponent
        self.name = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    static func with(id: String) -> InstalledApp? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).flatMap(InstalledApp.init)
    }

    /// Reads the usual folders, by name. Takes a few tenths of a second.
    static func all() -> [InstalledApp] {
        let files = FileManager.default
        var found: [String: InstalledApp] = [:]
        func search(_ url: URL, depth: Int) {
            if url.pathExtension == "app" {
                if let app = InstalledApp(url: url), found[app.id] == nil { found[app.id] = app }
            } else if depth > 0 {
                let contents = try? files.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: [.localizedNameKey], options: .skipsHiddenFiles)
                for item in contents ?? [] where item.hasDirectoryPath { search(item, depth: depth - 1) }
            }
        }
        search(URL(fileURLWithPath: "/Applications"), depth: 3)
        search(files.homeDirectoryForCurrentUser.appendingPathComponent("Applications"), depth: 3)
        search(URL(fileURLWithPath: "/System/Applications"), depth: 2)
        search(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), depth: 0)
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// The open list of apps. Made when it opens, so that it shows the apps there
/// are now.
@MainActor
@Observable
final class AppChooserModel {
    /// Nil while the folders are being read.
    private(set) var apps: [InstalledApp]?
    var search = ""
    var hovered: String?

    init(ids: [String]) {
        Task {
            let all = await Task.detached { InstalledApp.all() }.value
            // The chosen ones first, as of now: a row must not jump away when
            // it is clicked.
            apps = all.filter { ids.contains($0.id) } + all.filter { !ids.contains($0.id) }
        }
    }

    var shown: [InstalledApp] {
        let search = search.trimmingCharacters(in: .whitespaces)
        guard !search.isEmpty else { return apps ?? [] }
        return (apps ?? []).filter {
            // The name of the file too: 飞书 is also found as Lark.
            $0.name.localizedStandardContains(search)
                || $0.url.deletingPathExtension().lastPathComponent.localizedStandardContains(search)
        }
    }
}

/// The control of a setting of the type `apps`: the icons of the chosen apps,
/// and a button that opens a list to tick them in.
struct AppsSetting: View {
    let title: String
    /// Bundle ids, also of apps that are not on this Mac.
    let ids: [String]
    /// Not nil while the list is open.
    @Binding var chooser: AppChooserModel?
    let toggle: (String) -> Void

    private var chosen: [InstalledApp] {
        ids.compactMap(InstalledApp.with(id:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static let shownIcons = 5

    var body: some View {
        let chosen = chosen
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                ForEach(chosen.prefix(Self.shownIcons)) { app in
                    AppIcon(app: app, size: 22).help(app.name)
                }
                if chosen.count > Self.shownIcons {
                    Text("+\(chosen.count - Self.shownIcons)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help(chosen.dropFirst(Self.shownIcons).map(\.name).joined(separator: "\n"))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(chosen.map(\.name).joined(separator: ", "))
            Button(L("Choose…")) { chooser = AppChooserModel(ids: ids) }
                .accessibilityLabel("\(title): \(L("Choose…"))")
                .popover(isPresented: Binding(get: { chooser != nil }, set: { if !$0 { chooser = nil } }), arrowEdge: .bottom) {
                    if let chooser { AppChooser(model: chooser, ids: ids, toggle: toggle) }
                }
        }
    }
}

private struct AppIcon: View {
    let app: InstalledApp
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
            .resizable()
            .frame(width: size, height: size)
    }
}

private struct AppChooser: View {
    @Bindable var model: AppChooserModel
    let ids: [String]
    let toggle: (String) -> Void

    @FocusState private var isSearching: Bool

    var body: some View {
        let shown = model.shown
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("Search"), text: $model.search)
                    .textFieldStyle(.plain)
                    .focused($isSearching)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            Divider()
            if model.apps != nil, shown.isEmpty {
                Text(L("No apps found"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { app in
                            AppRow(app: app, isChosen: ids.contains(app.id), model: model) { toggle(app.id) }
                        }
                    }
                    .padding(6)
                }
            }
        }
        .frame(width: 290, height: 380)
        // Not like the value of a settings row, which this belongs to.
        .multilineTextAlignment(.leading)
        .foregroundStyle(Color.primary)
        .onAppear { isSearching = true }
    }
}

private struct AppRow: View {
    let app: InstalledApp
    let isChosen: Bool
    let model: AppChooserModel
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 9) {
                AppIcon(app: app, size: 24)
                Text(app.name).lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.primary.opacity(model.hovered == app.id ? 0.07 : 0), in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isInside in
            if isInside { model.hovered = app.id } else if model.hovered == app.id { model.hovered = nil }
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
