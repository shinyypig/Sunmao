import Carbon.HIToolbox
import Foundation
import JavaScriptCore

/// `sunmao.inputSource`: the keyboard layout or input method that is typed with.
///
///     sunmao.inputSource.current()           -> source | null
///     sunmao.inputSource.list()              -> [source]
///     sunmao.inputSource.select(id)          -> Promise<source>
///     sunmao.inputSource.onChange(callback)  -> unsubscribe
///
/// Text Input Sources may only be used on the main thread.
final class InputSourceModule: HostModule {
    static let name = "inputSource"
    static let permission: String? = "inputSource"

    private let context: PluginContext
    /// Only touched on the plugin queue.
    private var callbacks: [UUID: JSValue] = [:]
    private var observers: [UUID: NSObjectProtocol] = [:]

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("current") { _ in
            try onMainQueue { InputSources.current() } ?? NSNull()
        }

        namespace.setFunction("list") { _ in
            try onMainQueue { InputSources.all().compactMap(InputSources.describe) }
        }

        namespace.setFunction("select") { [unowned self] arguments in
            let id = try arguments.string(at: 0, "id")
            return self.context.makePromise(in: JSContext.current()) { settle in
                DispatchQueue.main.async {
                    guard let source = InputSources.all().first(where: { InputSources.id(of: $0) == id }),
                          let plain = InputSources.describe(source)
                    else {
                        return settle(.failure(PluginError("no input source \"\(id)\" is turned on")))
                    }
                    let status = TISSelectInputSource(source)
                    settle(status == noErr
                        ? .success(plain)
                        : .failure(PluginError("macOS refused to switch the input source (error \(status))")))
                }
            }
        }

        namespace.setFunction("onChange") { [unowned self] arguments in
            let id = UUID()
            self.callbacks[id] = try arguments.function(at: 0, "callback")
            let context = self.context
            self.observers[id] = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                object: nil, queue: .main
            ) { [weak self] _ in
                guard let plain = MainActor.assumeIsolated({ InputSources.current() }) else { return }
                context.perform { self?.callbacks[id]?.call(withArguments: [plain]) }
            }
            let unsubscribe: @convention(block) () -> Void = { [weak self] in self?.unsubscribe(id) }
            return JSValue(object: unsubscribe, in: JSContext.current())
        }
    }

    func teardown() {
        for id in Array(observers.keys) { unsubscribe(id) }
    }

    private func unsubscribe(_ id: UUID) {
        callbacks.removeValue(forKey: id)
        if let observer = observers.removeValue(forKey: id) {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }
}

@MainActor
private enum InputSources {
    /// Those in the input menu that can be chosen: not the emoji palette, and
    /// not an input method that is only the parent of its modes.
    static func all() -> [TISInputSource] {
        let filter = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as Any,
            kTISPropertyInputSourceIsSelectCapable as String: true,
        ] as CFDictionary
        return TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    }

    static func current() -> [String: Any]? {
        TISCopyCurrentKeyboardInputSource().flatMap { describe($0.takeRetainedValue()) }
    }

    static func id(of source: TISInputSource) -> String? {
        property(source, kTISPropertyInputSourceID) as? String
    }

    static func describe(_ source: TISInputSource) -> [String: Any]? {
        guard let id = id(of: source) else { return nil }
        return [
            "id": id,
            "name": property(source, kTISPropertyLocalizedName) as? String ?? id,
            "language": (property(source, kTISPropertyInputSourceLanguages) as? [String])?.first ?? NSNull(),
        ]
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> AnyObject? {
        TISGetInputSourceProperty(source, key).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
    }
}
