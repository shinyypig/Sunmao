import CoreGraphics
import Foundation
import JavaScriptCore
import Vision

/// `sunmao.ocr`: text recognition with the Vision framework, on device.
///
///     sunmao.ocr.recognize(image, {languages})
///         -> Promise<{text, lines: [{text, x, y, width, height}]}>
final class OCRModule: HostModule {
    static let name = "ocr"
    static let permission: String? = "ocr"

    private let context: PluginContext

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("recognize") { [unowned self] arguments in
            let stored = try self.context.images.stored(for: arguments.value(at: 0), "image")
            let languages = try OCRModule.languages(in: arguments.value(at: 1))
            return self.context.makePromise(in: JSContext.current()) { settle in
                DispatchQueue.global(qos: .userInitiated).async {
                    settle(Result { try TextRecognizer.recognize(stored.image, languages: languages) })
                }
            }
        }
    }

    private static func languages(in options: JSValue?) throws -> [String]? {
        guard let options else { return nil }
        guard options.isObject else {
            throw PluginError("options must be an object, like {languages: [\"en-US\"]}")
        }
        guard let value = options.objectForKeyedSubscript("languages"), !value.isUndefined, !value.isNull else {
            return nil
        }
        guard value.isArray, let languages = value.toArray() as? [String], !languages.isEmpty else {
            throw PluginError("languages must be a non-empty array of language tags, like [\"zh-Hans\", \"en-US\"]")
        }
        return languages
    }
}

/// The part that knows Vision and nothing about JavaScript.
enum TextRecognizer {
    /// Order matters to Vision: the first language picks the model, and the
    /// Chinese one also reads English, but not the other way around.
    static let defaultLanguages = ["zh-Hans", "zh-Hant", "en-US"]

    static func recognize(_ image: CGImage, languages: [String]?) throws -> [String: Any] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = try request.supportedRecognitionLanguages()
        request.recognitionLanguages = try (languages ?? defaultLanguages).map { tag in
            guard let match = match(tag, in: supported) else {
                throw PluginError(
                    "languages: \"\(tag)\" is not supported; use any of \(supported.joined(separator: ", "))")
            }
            return match
        }

        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            throw PluginError("text recognition failed: \(error.localizedDescription)")
        }

        var texts: [String] = []
        var lines: [[String: Any]] = []
        for observation in request.results ?? [] {
            guard let text = observation.topCandidates(1).first?.string else { continue }
            let frame = pixelFrame(observation.boundingBox, width: image.width, height: image.height)
            texts.append(text)
            lines.append([
                "text": text,
                "x": Double(frame.minX), "y": Double(frame.minY),
                "width": Double(frame.width), "height": Double(frame.height),
            ])
        }
        return ["text": texts.joined(separator: "\n"), "lines": lines]
    }

    /// Vision's boxes are fractions of the image with the origin at the
    /// bottom left; ours are whole pixels with the origin at the top left.
    static func pixelFrame(_ box: CGRect, width: Int, height: Int) -> CGRect {
        // Rounds the edges and not the size, so that neighbours stay aligned.
        func edge(_ fraction: CGFloat, _ length: Int) -> CGFloat {
            min(max((fraction * CGFloat(length)).rounded(), 0), CGFloat(length))
        }
        let left = edge(box.minX, width), right = edge(box.maxX, width)
        let top = edge(1 - box.maxY, height), bottom = edge(1 - box.minY, height)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Finds Vision's spelling of a language tag: exact, then the same
    /// language and script ("zh-CN" is "zh-Hans"), whatever the region.
    static func match(_ tag: String, in supported: [String]) -> String? {
        if let exact = supported.first(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            return exact
        }
        func key(_ tag: String) -> String {
            let language = Locale.Language(identifier: Locale.Language(identifier: tag).maximalIdentifier)
            return "\(language.languageCode?.identifier ?? tag)-\(language.script?.identifier ?? "")"
        }
        let wanted = key(tag)
        return supported.first { key($0) == wanted }
    }
}
