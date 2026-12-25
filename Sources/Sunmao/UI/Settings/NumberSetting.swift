import Foundation

/// The arithmetic and text of `number` settings.
enum NumberSetting {
    /// Enough for any sensible setting, and hides binary rounding errors.
    private static let fractionDigits = 10

    private static func formatter(_ locale: Locale) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = fractionDigits
        return formatter
    }

    static func text(_ number: Double, locale: Locale = .current) -> String {
        formatter(locale).string(from: number as NSNumber) ?? "\(number)"
    }

    /// The number the user typed, or nil if it is not one.
    static func parse(_ text: String, locale: Locale = .current) -> Double? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A decimal point is accepted everywhere, whatever the locale uses.
        let number = Double(text) ?? formatter(locale).number(from: text)?.doubleValue
        return number.flatMap { $0.isFinite ? $0 : nil }
    }

    static func clamp(_ number: Double, min: Double?, max: Double?) -> Double {
        // The same order as `SettingDefinition.normalized`.
        Swift.min(Swift.max(number, min ?? -.infinity), max ?? .infinity)
    }

    /// The value one click of the stepper away.
    static func stepped(_ number: Double, up: Bool, step: Double?, min: Double?, max: Double?) -> Double {
        var size = 1.0
        if let step, step.isFinite, step > 0 { size = step }
        let next = number + (up ? size : -size)
        // 0.1 + 0.2 should give 0.3. Beyond 1e5 a Double has no exact
        // eleventh decimal to round to.
        let scale = pow(10, Double(fractionDigits))
        let rounded = abs(next) < 1e5 ? (next * scale).rounded() / scale : next
        return clamp(rounded, min: min, max: max)
    }

    /// The allowed range in words, when both ends are given.
    static func range(min: Double?, max: Double?, locale: Locale = .current) -> String? {
        guard let min, let max else { return nil }
        return L("%@ to %@", text(min, locale: locale), text(max, locale: locale))
    }
}
