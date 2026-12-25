import Foundation
import JavaScriptCore

/// One line of a status item's menu, as plain data for the main thread.
struct MenuEntry: Equatable {
    var title = ""
    var isChecked = false
    var isSeparator = false
    /// Stands for the entry's `onClick`, which stays on the plugin queue.
    /// Nil shows the entry greyed out.
    var callbackID: Int?

    /// Parses `[{title, onClick, checked, separator}]` on the plugin queue.
    /// `register` is given each `onClick` and returns the id to refer to it by.
    static func parse(_ values: [JSValue], register: (JSValue) -> Int) throws -> [MenuEntry] {
        try values.enumerated().map { index, value in
            let name = "menu[\(index)]"
            guard !value.isUndefined, !value.isNull else { throw PluginError("\(name) must be an object") }
            let options = try UIOptions(value, name, path: name + ".")
            if try options.bool("separator") == true {
                return MenuEntry(isSeparator: true)
            }
            guard let title = try options.string("title") else {
                throw PluginError("\(name).title must be a string (or use {separator: true})")
            }
            return MenuEntry(
                title: title,
                isChecked: try options.bool("checked") ?? false,
                callbackID: try options.function("onClick").map(register)
            )
        }
    }
}
