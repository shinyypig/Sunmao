import Foundation

/// What the picker shows and searches for one item. The item's value stays on
/// the plugin side; the picker reports an index.
struct PickerItem {
    let title: String
    let subtitle: String?

    fileprivate let titleKey: [UInt16]
    fileprivate let subtitleKey: [UInt16]

    /// Longer text is cut off: it would not fit in a row, and filtering runs
    /// on the main thread at every keystroke.
    static let maxLength = 500

    init(title: String, subtitle: String?) {
        self.title = PickerItem.singleLine(title)
        self.subtitle = subtitle.map(PickerItem.singleLine)
        titleKey = PickerFilter.key(self.title)
        subtitleKey = PickerFilter.key(self.subtitle ?? "")
    }

    private static func singleLine(_ text: String) -> String {
        String(String.UnicodeScalarView(text.prefix(maxLength).unicodeScalars.map {
            CharacterSet.newlines.contains($0) || $0 == "\t" ? " " : $0
        }))
    }
}

/// Filtering and ranking for the picker.
///
/// The query is split at whitespace, and every term has to match the title or
/// the subtitle. A term matches as a substring, or as a subsequence that
/// starts at the beginning of a word and is not too spread out ("vsc" finds
/// "Visual Studio Code"). Equally good matches keep the plugin's order, which
/// often means something (most recent first, for example).
enum PickerFilter {
    /// Indices into `items`, best match first.
    static func matches(_ query: String, in items: [PickerItem]) -> [Int] {
        let terms = query.split(whereSeparator: \.isWhitespace).map { key(String($0)) }.filter { !$0.isEmpty }
        guard !terms.isEmpty else { return Array(items.indices) }

        var found: [(index: Int, score: Int)] = []
        for (index, item) in items.enumerated() {
            var total = 0
            var matched = true
            for term in terms {
                // Below any title match of the same kind, above the next kind.
                let inTitle = score(term, in: item.titleKey)
                let inSubtitle = score(term, in: item.subtitleKey).map { max($0 - 50, 0) }
                guard let best = [inTitle, inSubtitle].compactMap({ $0 }).max() else {
                    matched = false
                    break
                }
                total += best
            }
            if matched { found.append((index, total)) }
        }
        found.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
        return found.map(\.index)
    }

    /// Case, accents and full-width forms do not matter when searching.
    static func key(_ text: String) -> [UInt16] {
        Array(text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil
        ).utf16)
    }

    /// Exact 1000, prefix 900, at a word start 800, elsewhere 700,
    /// subsequence 1...400 by compactness; nil when there is no match.
    static func score(_ term: [UInt16], in text: [UInt16]) -> Int? {
        guard !term.isEmpty, term.count <= text.count else { return nil }
        if term == text { return 1000 }

        var best: Int?
        for start in 0...(text.count - term.count)
        where text[start] == term[0] && text[start..<(start + term.count)].elementsEqual(term) {
            if start == 0 { return 900 }
            if isWordStart(start, in: text) { return 800 }
            best = 700
        }
        return best ?? subsequenceScore(term, in: text)
    }

    private static func subsequenceScore(_ term: [UInt16], in text: [UInt16]) -> Int? {
        guard term.count > 1 else { return nil }
        let maxSpan = term.count * 8
        var shortest: Int?
        for start in text.indices where text[start] == term[0] && isWordStart(start, in: text) {
            var matched = 1
            var position = start + 1
            while matched < term.count, position < text.count, position - start < maxSpan {
                if text[position] == term[matched] { matched += 1 }
                position += 1
            }
            if matched == term.count {
                shortest = min(shortest ?? .max, position - start)
            }
        }
        return shortest.map { max(1, 400 * term.count / $0) }
    }

    /// Scripts without spaces, such as Chinese, have no visible word starts:
    /// every character outside ASCII counts as one.
    private static func isWordStart(_ index: Int, in text: [UInt16]) -> Bool {
        guard index > 0, isASCIIAlphanumeric(text[index]) else { return true }
        return !isASCIIAlphanumeric(text[index - 1])
    }

    private static func isASCIIAlphanumeric(_ unit: UInt16) -> Bool {
        (48...57).contains(unit) || (65...90).contains(unit) || (97...122).contains(unit)
    }
}
