import Foundation

/// Gets a plugin ready to install: copies a local folder or downloads a
/// GitHub repository, and checks that there is a usable plugin in it.
/// `PluginManager.install` then puts it in place.
enum PluginInstaller {
    /// A checked copy of a plugin, waiting in a temporary folder.
    struct Candidate {
        let manifest: PluginManifest
        let folder: URL
        fileprivate let workspace: URL

        /// Deletes what is left of it. Call when done, installed or not.
        func cleanUp() { try? FileManager.default.removeItem(at: workspace) }
    }

    struct GitHubAddress: Equatable {
        let owner: String
        let repository: String
        /// A branch, tag or commit; nil for the default branch.
        var reference: String?
        /// The plugin's folder inside the repository; empty for its root.
        var path = ""

        var archive: URL {
            var url = URL(string: "https://codeload.github.com")!
            for part in [owner, repository, "zip", reference ?? "HEAD"] { url.appendPathComponent(part) }
            return url
        }
    }

    /// Limits that no plugin comes near, but a folder chosen by mistake does.
    static let maxBytes = 50_000_000
    static let maxFiles = 2_000

    // MARK: Addresses

    /// Reads `owner/repo`, or the address of a repository or of a folder in
    /// one as copied from the browser.
    static func parse(_ text: String) throws -> GitHubAddress {
        let problem = PluginError(L("Enter a GitHub address, like https://github.com/owner/repository"))
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = rest.range(of: "://") {
            guard rest[..<scheme.lowerBound].lowercased() == "https" else { throw problem }
            rest = String(rest[scheme.upperBound...])
            guard let host = rest.split(separator: "/").first?.lowercased(),
                  host == "github.com" || host == "www.github.com" else { throw problem }
            rest = String(rest.dropFirst(host.count))
        } else if rest.lowercased().hasPrefix("github.com/") {
            rest = String(rest.dropFirst("github.com/".count))
        }
        rest = String(rest.prefix { $0 != "?" && $0 != "#" })

        let parts = rest.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        guard parts.count >= 2 else { throw problem }
        var repository = parts[1]
        if repository.hasSuffix(".git") { repository.removeLast(4) }
        let isName = { (name: String) in
            name.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil && name != "." && name != ".."
        }
        guard isName(parts[0]), isName(repository) else { throw problem }

        var address = GitHubAddress(owner: parts[0], repository: repository)
        if parts.count > 2 {
            // .../tree/<branch>/<folder>. A branch with a slash in its name
            // cannot be told apart from a folder; the first part is taken.
            guard parts[2] == "tree", parts.count > 3, isName(parts[3]) else { throw problem }
            address.reference = parts[3]
            let folders = parts.dropFirst(4)
            guard !folders.contains(where: { $0 == ".." || $0 == "." || $0.contains("/") }) else { throw problem }
            address.path = folders.joined(separator: "/")
        }
        return address
    }

    // MARK: Preparing

    static func prepare(folder: URL) async throws -> Candidate {
        try await inWorkspace { workspace in
            try candidate(from: folder.resolvingSymlinksInPath(), in: workspace)
        }
    }

    static func prepare(_ address: GitHubAddress) async throws -> Candidate {
        try await inWorkspace { workspace in
            let archive = workspace.appendingPathComponent("archive.zip")
            try await download(address, to: archive)

            let unpacked = workspace.appendingPathComponent("unpacked", isDirectory: true)
            try unpack(archive, to: unpacked)
            // GitHub puts everything in one folder named after repository
            // and commit.
            let entries = try FileManager.default.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
            guard entries.count == 1, let root = entries.first else {
                throw PluginError(L("The download does not look like a GitHub repository"))
            }
            let folder = address.path.isEmpty ? root : root.appendingPathComponent(address.path, isDirectory: true)
            guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("manifest.json").path) else {
                throw PluginError(address.path.isEmpty
                    ? L("This repository has no manifest.json at its top level. If the plugin is in a folder, use the address of that folder.")
                    : L("The folder \"%@\" has no manifest.json", address.path))
            }
            // A folder reached through a link could be anywhere on this Mac.
            let real = root.resolvingSymlinksInPath().path + (address.path.isEmpty ? "" : "/" + address.path)
            guard folder.resolvingSymlinksInPath().path == real else {
                throw PluginError(L("Plugins must not contain symbolic links (%@)", address.path))
            }
            return try candidate(from: folder, in: workspace)
        }
    }

    private static func inWorkspace(_ work: (URL) async throws -> Candidate) async throws -> Candidate {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("sunmao-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        do {
            return try await work(workspace)
        } catch {
            try? FileManager.default.removeItem(at: workspace)
            throw error
        }
    }

    /// Checks the plugin and copies it, without what version control keeps.
    private static func candidate(from source: URL, in workspace: URL) throws -> Candidate {
        // First, so that a wrong folder fails before anything is copied.
        let manifest = try PluginManifest.load(from: source)
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent(manifest.entry).path) else {
            throw PluginError(L("%@ not found", manifest.entry))
        }

        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: source, includingPropertiesForKeys: Array(keys)) else {
            throw PluginError(L("The folder could not be read"))
        }
        var bytes = 0, count = 0
        for case let file as URL in files {
            // Only the one that is left out of the copy.
            if files.level == 1, file.lastPathComponent == ".git" { files.skipDescendants(); continue }
            let values = try file.resourceValues(forKeys: keys)
            // A link could pass off any file of the user's as the plugin's.
            guard values.isSymbolicLink != true else {
                throw PluginError(L("Plugins must not contain symbolic links (%@)", file.lastPathComponent))
            }
            count += 1
            bytes += values.fileSize ?? 0
            guard bytes <= maxBytes, count <= maxFiles else {
                throw PluginError(L("This folder is too large to be a plugin"))
            }
        }

        let copy = workspace.appendingPathComponent("plugin", isDirectory: true)
        try FileManager.default.copyItem(at: source, to: copy)
        try? FileManager.default.removeItem(at: copy.appendingPathComponent(".git"))
        return Candidate(manifest: manifest, folder: copy, workspace: workspace)
    }

    private static func download(_ address: GitHubAddress, to file: URL) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let (downloaded, response) = try await session.download(from: address.archive)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200:
            break
        case 404:
            throw PluginError(L("GitHub has no such repository or branch, or it is private"))
        case let status:
            throw PluginError(L("GitHub answered with status %@", "\(status)"))
        }
        let size = try downloaded.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maxBytes else { throw PluginError(L("This repository is too large to be a plugin")) }
        try FileManager.default.moveItem(at: downloaded, to: file)
    }

    private static func unpack(_ archive: URL, to folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, folder.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw PluginError(L("The download could not be unpacked")) }
    }
}
