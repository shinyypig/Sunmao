import Foundation
import JavaScriptCore

/// One line of a status item's menu, as plain data for the main thread.
struct MenuEntry: Equatable {
    /// A segment with a symbol, in a row of them.
    struct Choice: Equatable {
        /// Shown below the symbol.
        let title: String
        let symbol: String
        var isChecked: Bool
        let callbackID: Int?
    }

    /// What a line shows once it is unfolded.
    struct Section: Equatable {
        struct Tile: Equatable {
            let title: String
            var isChecked: Bool
            /// From -1 to 1, empty for none.
            let curve: [Double]
            let callbackID: Int?
        }

        struct Switch: Equatable {
            let title: String
            var isOn: Bool
            let callbackID: Int?
        }

        var tiles: [Tile]
        var switches: [Switch]
    }

    var title = ""
    /// With one, the entry is a heading.
    var detail: String?
    var detailSymbol: String?
    var isChecked = false
    var isSeparator = false
    /// Stands for the entry's `onClick`, which stays on the plugin queue.
    /// Nil shows the entry greyed out.
    var callbackID: Int?
    var choices: [Choice] = []

    var section: Section?

    static let maxChoices = 6
    static let maxTiles = 12
    static let maxSwitches = 4

    /// Whether an entry on screen can turn into this one.
    func hasShape(of other: MenuEntry) -> Bool {
        isSeparator == other.isSeparator && (detail == nil) == (other.detail == nil)
            && choices.count == other.choices.count
            && section?.tiles.count == other.section?.tiles.count
            && section?.switches.count == other.section?.switches.count
    }

    /// Parses the array `menu` on the plugin queue; see docs/api/ui.md.
    /// `register` is given each `onClick` and returns the id to refer to it by.
    static func parse(_ values: [JSValue], register: (JSValue) -> Int) throws -> [MenuEntry] {
        try values.enumerated().map { index, value in
            let name = "menu[\(index)]"
            let options = try fields(of: value, name)
            if try options.bool("separator") == true {
                return MenuEntry(isSeparator: true)
            }
            if let choices = try options.array("choices") {
                guard (1...maxChoices).contains(choices.count) else {
                    throw PluginError("\(name).choices must have 1 to \(maxChoices) entries")
                }
                return MenuEntry(choices: try choices.enumerated().map { index, value in
                    let name = "\(name).choices[\(index)]"
                    let options = try fields(of: value, name)
                    guard let title = try options.text("title"), let symbol = try options.text("symbol") else {
                        throw PluginError("\(name) needs a title and a symbol")
                    }
                    return Choice(
                        title: title, symbol: symbol, isChecked: try options.bool("checked") ?? false,
                        callbackID: try options.function("onClick").map(register))
                })
            }
            guard let title = try options.string("title") else {
                throw PluginError("\(name).title must be a string (or use {separator: true})")
            }
            return MenuEntry(
                title: title,
                detail: try options.string("detail"),
                detailSymbol: try options.text("detailSymbol"),
                isChecked: try options.bool("checked") ?? false,
                callbackID: try options.function("onClick").map(register),
                section: try section(options, name, register: register)
            )
        }
    }

    private static func section(_ options: UIOptions, _ name: String, register: (JSValue) -> Int) throws -> Section? {
        guard let tiles = try options.array("tiles") else { return nil }
        let switches = try options.array("switches") ?? []
        guard (1...maxTiles).contains(tiles.count) else {
            throw PluginError("\(name).tiles must have 1 to \(maxTiles) entries")
        }
        guard switches.count <= maxSwitches else {
            throw PluginError("\(name).switches must have at most \(maxSwitches) entries")
        }
        return Section(
            tiles: try tiles.enumerated().map { index, value in
                let name = "\(name).tiles[\(index)]"
                let options = try fields(of: value, name)
                guard let title = try options.text("title") else { throw PluginError("\(name) needs a title") }
                let curve = try options.array("curve")?.map { point in
                    guard point.isNumber, (-1...1).contains(point.toDouble()) else {
                        throw PluginError("\(name).curve must be an array of numbers from -1 to 1")
                    }
                    return point.toDouble()
                }
                return Section.Tile(
                    title: title, isChecked: try options.bool("checked") ?? false, curve: curve ?? [],
                    callbackID: try options.function("onClick").map(register))
            },
            switches: try switches.enumerated().map { index, value in
                let name = "\(name).switches[\(index)]"
                let options = try fields(of: value, name)
                guard let title = try options.text("title") else { throw PluginError("\(name) needs a title") }
                return Section.Switch(
                    title: title, isOn: try options.bool("checked") ?? false,
                    callbackID: try options.function("onClick").map(register))
            })
    }

    private static func fields(of value: JSValue, _ name: String) throws -> UIOptions {
        guard !value.isUndefined, !value.isNull else { throw PluginError("\(name) must be an object") }
        return try UIOptions(value, name, path: name + ".")
    }
}
