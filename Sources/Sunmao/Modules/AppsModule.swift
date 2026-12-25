import AppKit
import JavaScriptCore

/// `sunmao.apps`: the apps that are running, and starting others.
///
///     sunmao.apps.frontmost()            -> app | null
///     sunmao.apps.list()                 -> [app]
///     sunmao.apps.activate(bundleId)     -> Promise<app>
///     sunmao.apps.hide(bundleId)         -> boolean
///     sunmao.apps.onActivate(callback)   -> unsubscribe
///     sunmao.apps.open(url)              -> Promise
final class AppsModule: HostModule {
    static let name = "apps"
    static let permission: String? = "apps"

    private let context: PluginContext
    /// Only touched on the plugin queue.
    private var callbacks: [UUID: JSValue] = [:]
    private var observers: [UUID: NSObjectProtocol] = [:]

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("frontmost") { _ in
            let app = try onMainQueue { NSWorkspace.shared.frontmostApplication }
            return app.map(AppsModule.describe) ?? NSNull()
        }

        namespace.setFunction("list") { _ in
            // Only those with a Dock icon: the others are helpers.
            try onMainQueue { NSWorkspace.shared.runningApplications }
                .filter { $0.activationPolicy == .regular && !$0.isTerminated }
                .map(AppsModule.describe)
        }

        namespace.setFunction("activate") { [unowned self] arguments in
            let bundleId = try arguments.string(at: 0, "bundleId")
            return self.context.makePromise(in: JSContext.current()) { settle in
                DispatchQueue.main.async {
                    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
                        return settle(.failure(PluginError("no app with the bundle id \"\(bundleId)\" is installed")))
                    }
                    // Also for one that is running: unlike asking the app to
                    // activate, this works from the background, and it opens
                    // a window if there is none.
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = true
                    NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
                        if let app {
                            settle(.success(AppsModule.describe(app)))
                        } else {
                            settle(.failure(PluginError(
                                "the app could not be opened: \(error?.localizedDescription ?? "unknown error")")))
                        }
                    }
                }
            }
        }

        namespace.setFunction("hide") { arguments in
            let bundleId = try arguments.string(at: 0, "bundleId")
            return NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                .map { $0.hide() }.contains(true)
        }

        namespace.setFunction("onActivate") { [unowned self] arguments in
            let id = UUID()
            self.callbacks[id] = try arguments.function(at: 0, "callback")
            let context = self.context
            let center = NSWorkspace.shared.notificationCenter
            self.observers[id] = center.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil
            ) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                else { return }
                let plain = AppsModule.describe(app)
                context.perform { self?.callbacks[id]?.call(withArguments: [plain]) }
            }
            let unsubscribe: @convention(block) () -> Void = { [weak self] in self?.unsubscribe(id) }
            return JSValue(object: unsubscribe, in: JSContext.current())
        }

        namespace.setFunction("open") { [unowned self] arguments in
            let text = try arguments.string(at: 0, "url")
            guard let url = URL(string: text) else { throw PluginError("url is not a valid URL") }
            if ["http", "https"].contains(url.scheme?.lowercased() ?? "https") {
                // The same rule as for requests: an address can carry data
                // away just as well when it is opened in the browser.
                try HTTPAccess.check(url, hosts: self.context.manifest.hosts ?? [])
            } else {
                try AppLinks.check(text, links: self.context.manifest.links ?? [])
            }
            return self.context.makePromise(in: JSContext.current()) { settle in
                // Otherwise macOS shows an alert of its own.
                guard NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
                    return settle(.failure(PluginError.noApp))
                }
                NSWorkspace.shared.open(url, configuration: .init()) { _, error in
                    settle(error.map { .failure(PluginError("could not open the URL: \($0.localizedDescription)")) }
                        ?? .success(nil))
                }
            }
        }
    }

    func teardown() {
        for id in Array(observers.keys) { unsubscribe(id) }
    }

    private func unsubscribe(_ id: UUID) {
        callbacks.removeValue(forKey: id)
        if let observer = observers.removeValue(forKey: id) {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    /// NSRunningApplication, unlike most of AppKit, is thread-safe.
    private static func describe(_ app: NSRunningApplication) -> [String: Any] {
        [
            "name": app.localizedName ?? "",
            "bundleId": app.bundleIdentifier ?? NSNull(),
            "pid": Int(app.processIdentifier),
            "active": app.isActive,
            "hidden": app.isHidden,
        ]
    }
}
