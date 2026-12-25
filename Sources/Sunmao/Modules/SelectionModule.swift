import AppKit
import ApplicationServices
import JavaScriptCore

/// `sunmao.selection`: the text selected in the app in front.
///
///     sunmao.selection.text({copy = true})   -> Promise<string | null>
final class SelectionModule: HostModule {
    static let name = "selection"
    static let permission: String? = "selection"

    private let context: PluginContext

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("text") { [unowned self] arguments in
            let copies = try UIOptions(arguments.value(at: 0), "options").bool("copy") ?? true
            return self.context.makePromise(in: JSContext.current()) { settle in
                guard Permission.accessibility.isGranted else {
                    return settle(.failure(PluginError("Accessibility permission is not granted to Sunmao")))
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    if let text = SelectionModule.focusedSelection() {
                        settle(.success(text))
                    } else if copies {
                        DispatchQueue.main.async {
                            SelectionCopier.copy { settle(.success($0 ?? NSNull())) }
                        }
                    } else {
                        settle(.success(NSNull()))
                    }
                }
            }
        }
    }

    /// Asks the app. Many answer, but browsers and Electron apps often do not.
    private static func focusedSelection() -> String? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.5)
        var text: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &text) == .success,
              let text = text as? String, !text.isEmpty else { return nil }
        return text
    }
}

/// Gets the selection by pressing Command-C, and puts the clipboard back as
/// it was. Main thread only.
@MainActor
private enum SelectionCopier {
    private static let maxBytes = 20_000_000
    private static var isCopying = false

    static func copy(_ done: @escaping (String?) -> Void) {
        let pasteboard = NSPasteboard.general
        // Rather no answer than losing what the user had copied.
        guard !isCopying, let saved = contents(of: pasteboard) else { return done(nil) }
        isCopying = true
        ClipboardWatcher.shared.suspend()
        let count = pasteboard.changeCount
        press()
        wait(for: pasteboard, after: count, attempts: 15) { changed in
            let text = changed ? pasteboard.string(forType: .string) : nil
            if changed {
                pasteboard.clearContents()
                if !saved.isEmpty { pasteboard.writeObjects(saved) }
            }
            ClipboardWatcher.shared.resume()
            isCopying = false
            done(text.flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    private static func press() {
        // A state of its own, so that the keys of the hot key, which may still
        // be down, do not mix in.
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: down)  // C
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    private static func wait(
        for pasteboard: NSPasteboard, after count: Int, attempts: Int, _ done: @escaping (Bool) -> Void
    ) {
        if pasteboard.changeCount != count, !(pasteboard.types ?? []).isEmpty { return done(true) }
        guard attempts > 0 else { return done(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            wait(for: pasteboard, after: count, attempts: attempts - 1, done)
        }
    }

    /// Nil if there is too much to put back.
    private static func contents(of pasteboard: NSPasteboard) -> [NSPasteboardItem]? {
        var bytes = 0
        var items: [NSPasteboardItem] = []
        for item in pasteboard.pasteboardItems ?? [] {
            let copy = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                bytes += data.count
                guard bytes <= maxBytes else { return nil }
                copy.setData(data, forType: type)
            }
            items.append(copy)
        }
        return items
    }
}
