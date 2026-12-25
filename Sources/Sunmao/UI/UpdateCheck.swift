import Foundation
import Observation

/// Asks GitHub for a newer release, only when the user clicks the button.
/// Nothing is downloaded: the result leads to the page of the release.
@MainActor
@Observable
final class UpdateCheck {
    enum Status: Equatable {
        case idle, checking, upToDate
        case available(Release)
        case failed(String)
    }

    struct Release: Equatable {
        let version: Version
        let tag: String
        /// Made from the tag, not taken from the answer.
        var page: URL { UpdateCheck.releases.appendingPathComponent("tag").appendingPathComponent(tag) }
    }

    /// Numbers separated by dots; missing ones count as 0.
    struct Version: Comparable {
        let numbers: [Int]

        init?(_ text: String) {
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            let numbers = parts.compactMap { part in part.allSatisfy(\.isASCII) && part.allSatisfy(\.isNumber) ? Int(part) : nil }
            guard !parts.isEmpty, parts.count <= 4, numbers.count == parts.count else { return nil }
            self.numbers = numbers + Array(repeating: 0, count: 4 - numbers.count)
        }

        static func < (a: Version, b: Version) -> Bool { a.numbers.lexicographicallyPrecedes(b.numbers) }
    }

    nonisolated static let releases = URL(string: "https://github.com/shinyypig/Sunmao/releases")!
    private nonisolated static let api = URL(string: "https://api.github.com/repos/shinyypig/Sunmao/releases?per_page=20")!

    private(set) var status = Status.idle
    private let fetch: @Sendable () async throws -> (Data, Int)

    init(fetch: @escaping @Sendable () async throws -> (Data, Int) = UpdateCheck.fetch) {
        self.fetch = fetch
    }

    func check(current: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") async {
        guard status != .checking else { return }
        status = .checking
        do {
            let (data, code) = try await fetch()
            // 403 and 429: too many requests from this network address.
            guard code != 403, code != 429 else {
                status = .failed(L("GitHub is not answering more requests right now. Try again in an hour."))
                return
            }
            guard code == 200 else { throw PluginError("HTTP \(code)") }
            let newest = try Self.newest(in: data)
            if let newest, let version = Version(current), newest.version > version {
                status = .available(newest)
            } else {
                status = .upToDate
            }
        } catch {
            status = .failed(L("Could not check for updates: %@", error.localizedDescription))
        }
    }

    /// Forgets a result, which would be out of date the next time.
    func reset() {
        if status != .checking { status = .idle }
    }

    /// Previews count, because so far there is nothing else.
    nonisolated static func newest(in data: Data) throws -> Release? {
        struct Entry: Decodable {
            let tag_name: String
            let draft: Bool
        }
        return try JSONDecoder().decode([Entry].self, from: data)
            .filter { !$0.draft && $0.tag_name.hasPrefix("v") }
            .compactMap { entry in
                Version(String(entry.tag_name.dropFirst())).map { Release(version: $0, tag: entry.tag_name) }
            }
            .max { $0.version < $1.version }
    }

    @Sendable private nonisolated static func fetch() async throws -> (Data, Int) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: api)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
