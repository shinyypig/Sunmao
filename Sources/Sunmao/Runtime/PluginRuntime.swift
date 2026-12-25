import Foundation
import JavaScriptCore

/// One loaded plugin: its JavaScript context, the host modules it was given,
/// and its timers. Everything in here runs on the plugin's own queue, except
/// `start` and `stop`, which may be called from anywhere.
final class PluginRuntime {
    let context: PluginContext

    private var js: JSContext?
    private var modules: [HostModule] = []
    private var timers: [Int: DispatchSourceTimer] = [:]
    private var nextTimerID = 1
    private var booting = false
    private var bootError: String?

    init(manifest: PluginManifest, directory: URL) {
        context = PluginContext(manifest: manifest, directory: directory)
    }

    /// Loads and runs the plugin's entry script. `completion` is called on
    /// the main queue with an error message, or nil on success. It is never
    /// called if the script does not return; see `PluginContext.responsivenessChanged`.
    func start(completion: @escaping (String?) -> Void) {
        context.perform { [self] in
            booting = true
            boot()
            booting = false
            let error = bootError
            DispatchQueue.main.async { completion(error) }
        }
    }

    /// Unloads the plugin. Pending callbacks are dropped.
    /// `completion` is called on the plugin queue once none of its code can
    /// run any more.
    func stop(completion: (() -> Void)? = nil) {
        context.invalidate()
        context.queue.async { [self] in
            for timer in timers.values { timer.cancel() }
            timers.removeAll()
            for module in modules { module.teardown() }
            modules.removeAll()
            context.images.removeAll()
            context.dropPendingPromises()
            js = nil
            completion?()
        }
    }

    // MARK: Boot

    private func boot() {
        guard let js = JSContext(virtualMachine: JSVirtualMachine()) else {
            bootError = "could not create a JavaScript context"
            return
        }
        self.js = js
        js.name = "Sunmao plugin: \(context.id)"
        js.exceptionHandler = { [weak self] _, exception in
            self?.report(exception)
        }

        installExecutionLimit(in: js)
        installRejectionLogging(in: js)
        installConsole(in: js)
        installTimers(in: js)
        installHostAPI(in: js)

        let entry = context.directory.appendingPathComponent(context.manifest.entry)
        guard let source = try? String(contentsOf: entry, encoding: .utf8) else {
            fail("\(context.manifest.entry) not found or not UTF-8")
            return
        }
        js.evaluateScript(source, withSourceURL: entry)
    }

    private func installHostAPI(in js: JSContext) {
        let manifest = context.manifest
        let sunmao = JSValue(newObjectIn: js)!
        sunmao.setObject(PluginManifest.currentAPIVersion, forKeyedSubscript: "apiVersion" as NSString)
        sunmao.setObject(
            ["id": manifest.id, "name": manifest.name, "version": manifest.version],
            forKeyedSubscript: "plugin" as NSString
        )

        sunmao.setObject(Localization.shared.current.rawValue, forKeyedSubscript: "language" as NSString)
        // `{name}` in a text stands for the value of that name.
        let makeTranslate = js.evaluateScript("""
            (function (table) {
                return function translate(text, values = {}) {
                    return String(table[text] ?? text).replace(/\\{(\\w+)\\}/g, (whole, name) =>
                        name in values ? String(values[name]) : whole);
                };
            })
            """)!
        let translate = makeTranslate.call(withArguments: [PluginManifest.translations(in: context.directory)])
        sunmao.setObject(translate, forKeyedSubscript: "translate" as NSString)

        // A module the manifest does not ask for still exists as a namespace,
        // so that using it fails with a message that says how to fix it.
        let makeDenied = js.evaluateScript("""
            (function (name, permission) {
                return new Proxy({}, {
                    get(_, property) {
                        if (typeof property === 'symbol') return undefined;
                        throw new Error('sunmao.' + name + ' is not available: add "' + permission +
                            '" to "permissions" in manifest.json');
                    }
                });
            })
            """)!

        var known: Set<String> = []
        for type in ModuleRegistry.all {
            if let permission = type.permission {
                known.insert(permission)
                if let lesser = type.lesserPermission { known.insert(lesser) }
                guard context.hasPermission(permission) || type.lesserPermission.map(context.hasPermission) == true else {
                    let denied = makeDenied.call(withArguments: [type.name, permission])
                    sunmao.setObject(denied, forKeyedSubscript: type.name as NSString)
                    continue
                }
            }
            let module = type.init(context: context)
            let namespace = JSValue(newObjectIn: js)!
            module.install(into: namespace)
            modules.append(module)
            sunmao.setObject(namespace, forKeyedSubscript: type.name as NSString)
        }

        for permission in manifest.grantedPermissions.subtracting(known).sorted() {
            context.log(.warn, "manifest.json: unknown permission \"\(permission)\" ignored")
        }

        js.setObject(sunmao, forKeyedSubscript: "sunmao" as NSString)
    }

    // MARK: Execution limit

    /// Lets the host interrupt JavaScript that does not return. Without it a
    /// plugin stuck in a loop would keep a thread spinning even after it has
    /// been unloaded.
    ///
    /// JavaScriptCore exports this function but declares it only in a private
    /// header, so it is looked up at run time. If it ever goes away, plugins
    /// still work; a stuck one then spins until Sunmao quits.
    private func installExecutionLimit(in js: JSContext) {
        guard ExecutionLimit.isAvailable else {
            context.log(.warn, "execution limit unavailable on this system")
            return
        }
        // The context outlives the JavaScript context: the runtime owns both.
        ExecutionLimit.arm(JSContextGetGroup(js.jsGlobalContextRef), Unmanaged.passUnretained(context).toOpaque())
    }

    // MARK: Unhandled rejections

    /// Logs promise rejections nobody handles. Without this an `async`
    /// function that throws fails without a trace, which is the most
    /// confusing way for a plugin to not work. Uses a JavaScriptCore function
    /// that is exported but declared only in a private header.
    private func installRejectionLogging(in js: JSContext) {
        typealias SetCallback = @convention(c) (
            JSGlobalContextRef?, JSObjectRef?, UnsafeMutablePointer<JSValueRef?>?
        ) -> Void
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        guard let symbol = dlsym(defaultHandle, "JSGlobalContextSetUnhandledRejectionCallback") else { return }

        let report: @convention(block) (JSValue?, JSValue?) -> Void = { [weak self] _, reason in
            guard let self, let reason else { return }
            var message = reason.toString() ?? "unknown reason"
            if reason.isObject, let stack = reason.objectForKeyedSubscript("stack"),
               stack.isString, !stack.toString().isEmpty {
                message += "\n" + stack.toString()
            }
            self.context.log(.error, "Unhandled promise rejection: " + message)
        }
        guard let function = JSValue(object: report, in: js) else { return }
        unsafeBitCast(symbol, to: SetCallback.self)(js.jsGlobalContextRef, function.jsValueRef, nil)
    }

    // MARK: console

    private func installConsole(in js: JSContext) {
        let native: @convention(block) (String, String) -> Void = { [weak self] level, message in
            let level = LogStore.Level(rawValue: level == "log" ? "info" : level) ?? .info
            self?.context.log(level, message)
        }
        let install = js.evaluateScript("""
            (function (native) {
                const format = (value) => {
                    if (typeof value === 'string') return value;
                    if (value instanceof Error) return value.stack ? value + '\\n' + value.stack : String(value);
                    try {
                        const json = JSON.stringify(value);
                        return json === undefined ? String(value) : json;
                    } catch (_) {
                        return String(value);
                    }
                };
                const console = {};
                for (const level of ['debug', 'log', 'info', 'warn', 'error']) {
                    console[level] = (...values) => native(level, values.map(format).join(' ').slice(0, 16100));
                }
                globalThis.console = console;
            })
            """)!
        install.call(withArguments: [unsafeBitCast(native, to: AnyObject.self)])
    }

    // MARK: Timers

    private func installTimers(in js: JSContext) {
        let global = js.globalObject!

        global.setFunction("setTimeout") { [unowned self] arguments in
            let callback = try arguments.function(at: 0, "callback")
            let delay = arguments.value(at: 1)?.toDouble() ?? 0
            return self.schedule(callback, milliseconds: delay, repeats: false)
        }
        global.setFunction("setInterval") { [unowned self] arguments in
            let callback = try arguments.function(at: 0, "callback")
            let interval = arguments.value(at: 1)?.toDouble() ?? 0
            return self.schedule(callback, milliseconds: interval, repeats: true)
        }
        let clear: ([JSValue]) throws -> Any? = { [unowned self] arguments in
            if let id = arguments.value(at: 0)?.toInt32(), let timer = self.timers.removeValue(forKey: Int(id)) {
                timer.cancel()
            }
            return nil
        }
        global.setFunction("clearTimeout", clear)
        global.setFunction("clearInterval", clear)
    }

    /// A year. Dispatch traps on intervals it cannot count in nanoseconds,
    /// and a plugin may well say "never" with a huge number.
    private static let maxDelay: Double = 365 * 24 * 60 * 60

    private func schedule(_ callback: JSValue, milliseconds: Double, repeats: Bool) -> Int {
        let id = nextTimerID
        nextTimerID += 1

        // NaN, from a calculation gone wrong, counts as 0 like in browsers.
        let seconds = (milliseconds.isNaN ? 0 : milliseconds) / 1000
        let delay = min(max(seconds, repeats ? 0.01 : 0), Self.maxDelay)
        // The source fires on a global queue and hops to the plugin queue
        // through `perform`, so timer callbacks are covered by the watchdog.
        // By the wall clock, so that time asleep counts.
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        if repeats {
            timer.schedule(wallDeadline: .now() + delay, repeating: delay)
        } else {
            timer.schedule(wallDeadline: .now() + delay)
        }
        // Set while a call is on its way, so that calls slower than their
        // interval are left out instead of piling up.
        let pending = PendingFlag()
        timer.setEventHandler { [weak self] in
            guard pending.set() else { return }
            self?.context.perform {
                pending.clear()
                guard let self, self.timers[id] != nil else { return }
                if !repeats {
                    self.timers.removeValue(forKey: id)?.cancel()
                }
                callback.call(withArguments: [])
            }
        }
        timers[id] = timer
        timer.resume()
        return id
    }

    private final class PendingFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var isSet = false

        /// False if it was set already.
        func set() -> Bool {
            lock.lock(); defer { lock.unlock() }
            defer { isSet = true }
            return !isSet
        }

        func clear() {
            lock.lock(); defer { lock.unlock() }
            isSet = false
        }
    }

    // MARK: Errors

    private func report(_ exception: JSValue?) {
        guard let exception else { return }
        var message = exception.toString() ?? "unknown error"
        if exception.isObject {
            if let stack = exception.objectForKeyedSubscript("stack"), stack.isString,
               !stack.toString().isEmpty {
                message += "\n" + stack.toString()
            } else if let line = exception.objectForKeyedSubscript("line"), line.isNumber {
                message += " (line \(line.toInt32()))"
            }
        }
        fail(message)
    }

    private func fail(_ message: String) {
        context.log(.error, message)
        if booting, bootError == nil {
            bootError = message.components(separatedBy: "\n").first ?? message
        }
    }
}

/// Wrapper around JavaScriptCore's script watchdog.
private enum ExecutionLimit {
    private typealias ShouldTerminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetLimit = @convention(c) (
        JSContextGroupRef?, Double, ShouldTerminate?, UnsafeMutableRawPointer?
    ) -> Void

    private static let setLimit: SetLimit? = {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        guard let symbol = dlsym(defaultHandle, "JSContextGroupSetExecutionTimeLimit") else { return nil }
        return unsafeBitCast(symbol, to: SetLimit.self)
    }()

    static var isAvailable: Bool { setLimit != nil }

    /// Has the watchdog ask `PluginContext.shouldTerminateScript` after the
    /// script has been running for a second.
    static func arm(_ group: JSContextGroupRef?, _ info: UnsafeMutableRawPointer) {
        setLimit?(group, 1, { js, info in
            guard let info else { return false }
            let context = Unmanaged<PluginContext>.fromOpaque(info).takeUnretainedValue()
            if context.shouldTerminateScript() { return true }
            // The watchdog asks only once per limit, so set it again to be
            // asked a second later.
            ExecutionLimit.arm(JSContextGetGroup(js), info)
            return false
        }, info)
    }
}
