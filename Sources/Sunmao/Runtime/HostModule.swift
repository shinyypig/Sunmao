import Foundation
import JavaScriptCore

/// One namespace of the host API, exposed to plugins as `sunmao.<name>`.
///
/// A new instance is created for every plugin that is allowed to use the
/// module, so a module can keep per-plugin state (registered hot keys, open
/// panels, event taps) in ordinary properties.
///
/// ## Threading
///
/// Each plugin has its own serial queue, and its JavaScript only ever runs
/// there. `init`, `install` and `teardown` are called on that queue, and so
/// are the functions a module exposes to JavaScript.
///
/// - Never touch a `JSValue` on any other thread. If the plugin is stuck in a
///   loop, doing so would block the caller, and the whole point of the
///   per-plugin queue is that a bad plugin cannot stall the host.
/// - Convert arguments to plain Swift values before leaving the plugin queue.
/// - For AppKit work, hop to the main queue with `DispatchQueue.main.async`.
/// - To call back into JavaScript from anywhere, use `PluginContext.call` or
///   `PluginContext.perform`.
///
/// - Never make the main thread wait for a plugin queue, and avoid
///   `DispatchQueue.main.sync` from a plugin queue where an asynchronous hop
///   will do: the plugin queue holds the JavaScript lock while it waits.
///
/// ## Registering
///
/// Add the type to `ModuleRegistry.all`.
protocol HostModule: AnyObject {
    /// The namespace: `"clipboard"` becomes `sunmao.clipboard`.
    static var name: String { get }

    /// The entry a plugin must list under `permissions` in its manifest to
    /// get this module, usually equal to `name`. `nil` means always available.
    static var permission: String? { get }

    /// A lesser permission that also gives the module, but only a part of its
    /// functions; the rest call `PluginContext.require(permission)`.
    static var lesserPermission: String? { get }

    init(context: PluginContext)

    /// Add the module's functions to `namespace`. See `JSValue.setFunction`.
    func install(into namespace: JSValue)

    /// The plugin is being unloaded or reloaded: release everything the
    /// plugin acquired through this module and drop stored JS callbacks.
    func teardown()
}

extension HostModule {
    static var lesserPermission: String? { nil }
    func teardown() {}
}

/// What a module knows about the plugin it serves.
final class PluginContext {
    let manifest: PluginManifest
    /// The plugin's folder (symlinks resolved).
    let directory: URL
    /// A folder the plugin's data may be written to. Created on demand by
    /// whoever writes there.
    let dataDirectory: URL
    /// The plugin's serial queue. All of its JavaScript runs here.
    let queue: DispatchQueue
    /// Images the plugin holds handles to. See `ImageStore`.
    let images = ImageStore()

    private let lock = NSLock()
    private var alive = true
    private var busySince: Date?
    private var isCheckScheduled = false
    private var isReportedStuck = false
    /// Called from any thread with false when the plugin's JavaScript has been
    /// running for `unresponsiveAfter` seconds, and with true when it returns
    /// after all. Set before the plugin starts.
    var responsivenessChanged: ((Bool) -> Void)?
    /// Called, from any thread, when the plugin had to be interrupted several
    /// times in a row: it would only go on like that.
    var isHopeless: (() -> Void)?
    private var interruptions = 0
    private var wasInterrupted = false
    private static let maxInterruptions = 3

    init(manifest: PluginManifest, directory: URL) {
        self.manifest = manifest
        self.directory = directory
        dataDirectory = Paths.data.appendingPathComponent(manifest.id, isDirectory: true)
        queue = DispatchQueue(label: "sunmao.plugin.\(manifest.id)")
    }

    var id: String { manifest.id }

    /// False once the plugin has been unloaded. Work scheduled through
    /// `perform` after that is dropped.
    var isAlive: Bool {
        lock.lock(); defer { lock.unlock() }
        return alive
    }

    func hasPermission(_ name: String) -> Bool {
        manifest.grantedPermissions.contains(name)
    }

    func require(_ permission: String) throws {
        guard hasPermission(permission) else {
            throw PluginError("not allowed: add \"\(permission)\" to \"permissions\" in manifest.json")
        }
    }

    func log(_ level: LogStore.Level, _ message: String) {
        LogStore.shared.log(id, level, message)
    }

    /// Runs `work` on the plugin queue, from any thread. Dropped if the
    /// plugin has been unloaded in the meantime.
    func perform(_ work: @escaping () -> Void) {
        queue.async { [self] in
            guard isAlive else { return }
            setBusy(Date())
            wasInterrupted = false
            work()
            setBusy(nil)
            interruptions = wasInterrupted ? interruptions + 1 : 0
            if interruptions == Self.maxInterruptions { isHopeless?() }
        }
    }

    /// Calls a JavaScript function on the plugin queue, from any thread.
    /// `arguments` must be plain values: String, NSNumber/Int/Double, Bool,
    /// arrays and dictionaries of those, or NSNull.
    func call(_ function: JSValue?, with arguments: [Any] = []) {
        guard let function else { return }
        perform {
            function.call(withArguments: arguments)
        }
    }

    /// Creates a JavaScript promise for work that finishes later.
    ///
    /// Call on the plugin queue. `start` runs immediately; the `settle`
    /// closure it receives may be called once, from any thread, with a plain
    /// value (see `call`) or an error whose description becomes the message
    /// of the rejection.
    func makePromise(
        in js: JSContext,
        _ start: (_ settle: @escaping (Result<Any?, Error>) -> Void) -> Void
    ) -> JSValue {
        // The resolve and reject functions stay in the context, so they are
        // only ever touched and released on the plugin queue, whichever
        // thread ends up dropping `settle`.
        let id = storePromise(in: js)
        start { [weak self] result in
            self?.perform {
                guard let self, let pending = self.takePromise(id) else { return }
                switch result {
                case .success(let value):
                    if let value {
                        pending.resolve?.call(withArguments: [value])
                    } else {
                        pending.resolve?.call(withArguments: [])
                    }
                case .failure(let error):
                    let jsError = JSValue.error(error, in: js) as Any
                    pending.reject?.call(withArguments: [jsError])
                }
            }
        }
        return pendingPromise(id) ?? JSValue(undefinedIn: js)
    }

    private struct PendingPromise {
        var promise: JSValue?
        var resolve: JSValue?
        var reject: JSValue?
    }

    private var pendingPromises: [Int: PendingPromise] = [:]
    private var nextPromiseID = 1

    private func storePromise(in js: JSContext) -> Int {
        var pending = PendingPromise()
        pending.promise = JSValue(newPromiseIn: js) { resolve, reject in
            pending.resolve = resolve
            pending.reject = reject
        }
        let id = nextPromiseID
        nextPromiseID += 1
        pendingPromises[id] = pending
        return id
    }

    private func pendingPromise(_ id: Int) -> JSValue? {
        let promise = pendingPromises[id]?.promise
        pendingPromises[id]?.promise = nil
        return promise
    }

    private func takePromise(_ id: Int) -> PendingPromise? {
        pendingPromises.removeValue(forKey: id)
    }

    /// Drops promises that will never settle. Called on the plugin queue
    /// when the plugin is unloaded.
    func dropPendingPromises() {
        pendingPromises.removeAll()
    }

    // MARK: Used by the runtime

    func invalidate() {
        lock.lock(); defer { lock.unlock() }
        alive = false
    }

    /// How long the plugin queue has been running a single piece of work.
    var busyDuration: TimeInterval? {
        lock.lock(); defer { lock.unlock() }
        return busySince.map { Date().timeIntervalSince($0) }
    }

    /// The longest a single piece of JavaScript may run before the host
    /// interrupts it.
    static let scriptTimeLimit: TimeInterval = 10

    /// Asked periodically while JavaScript is running: true interrupts it.
    func shouldTerminateScript() -> Bool {
        guard isAlive else { return true }
        guard (busyDuration ?? 0) > PluginContext.scriptTimeLimit else { return false }
        wasInterrupted = true
        log(.error, "interrupted: JavaScript ran for over \(Int(PluginContext.scriptTimeLimit)) seconds without returning")
        return true
    }

    static let unresponsiveAfter: TimeInterval = 3

    /// Schedules a look at the plugin only while it does something: an idle
    /// plugin must not wake the processor.
    private func setBusy(_ date: Date?) {
        lock.lock()
        busySince = date
        let schedules = date != nil && !isCheckScheduled
        if schedules { isCheckScheduled = true }
        let recovered = date == nil && isReportedStuck
        if recovered { isReportedStuck = false }
        lock.unlock()

        if schedules { check(after: Self.unresponsiveAfter) }
        if recovered { responsivenessChanged?(true) }
    }

    private func check(after delay: TimeInterval) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay + 0.1) { [weak self] in
            guard let self else { return }
            lock.lock()
            let elapsed = alive ? busySince.map { Date().timeIntervalSince($0) } : nil
            let isStuck = (elapsed ?? 0) >= Self.unresponsiveAfter
            if isStuck { isReportedStuck = true }
            isCheckScheduled = elapsed != nil && !isStuck
            lock.unlock()

            if isStuck {
                responsivenessChanged?(false)
            } else if let elapsed {
                // Busy with something newer.
                check(after: Self.unresponsiveAfter - elapsed)
            }
        }
    }
}

extension JSValue {
    /// The JavaScript `Error` for a Swift one: `message`, always English,
    /// `userMessage` in the user's language, and `code` where there is one.
    static func error(_ error: Error, in js: JSContext) -> JSValue? {
        let plugin = error as? PluginError
        let result = JSValue(newErrorFromMessage: plugin?.message ?? error.localizedDescription, in: js)
        result?.setObject(error.localizedDescription, forKeyedSubscript: "userMessage" as NSString)
        if let code = plugin?.code { result?.setObject(code.rawValue, forKeyedSubscript: "code" as NSString) }
        return result
    }

    /// Exposes a Swift closure as a JavaScript function on this object.
    ///
    /// The closure receives the call's arguments and returns a plain value
    /// (see `PluginContext.call`), a `JSValue`, or `nil` for `undefined`.
    /// Throwing turns into a JavaScript exception with the error's
    /// description as message, so validate arguments and `throw PluginError`.
    func setFunction(_ name: String, _ body: @escaping ([JSValue]) throws -> Any?) {
        let block: @convention(block) () -> JSValue = {
            let js = JSContext.current()!
            let arguments = JSContext.currentArguments() as? [JSValue] ?? []
            do {
                guard let result = try body(arguments) else {
                    return JSValue(undefinedIn: js)
                }
                if let value = result as? JSValue { return value }
                return JSValue(object: result, in: js)
            } catch {
                js.exception = JSValue.error(error, in: js)
                return JSValue(undefinedIn: js)
            }
        }
        setObject(block, forKeyedSubscript: name as NSString)
    }
}

extension Array where Element == JSValue {
    /// The argument at `index`, or nil when missing, `undefined` or `null`.
    func value(at index: Int) -> JSValue? {
        guard index < count else { return nil }
        let value = self[index]
        return value.isUndefined || value.isNull ? nil : value
    }

    func string(at index: Int, _ name: String) throws -> String {
        guard let value = value(at: index), value.isString else {
            throw PluginError("\(name) must be a string")
        }
        return value.toString()
    }

    func number(at index: Int, _ name: String) throws -> Double {
        guard let value = value(at: index), value.isNumber else {
            throw PluginError("\(name) must be a number")
        }
        return value.toDouble()
    }

    func function(at index: Int, _ name: String) throws -> JSValue {
        guard let value = value(at: index), value.isObject,
              value.context.evaluateScript("(f) => typeof f === 'function'")?
                .call(withArguments: [value])?.toBool() == true
        else {
            throw PluginError("\(name) must be a function")
        }
        return value
    }
}
