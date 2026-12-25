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
                    settle(Result {
                        try TextRecognitionProcess.recognize(stored.image, scale: stored.scale, languages: languages)
                    })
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

/// Runs the recognition in a second, short-lived copy of Sunmao. Vision keeps
/// its models, well over 100 MB, for as long as the process lives that used
/// them, and offers no way to let go of them.
enum TextRecognitionProcess {
    static let argument = "--recognize-text"
    /// The very first time on a Mac, the system prepares the models.
    private static let timeout: TimeInterval = 120

    static func recognize(_ image: CGImage, scale: CGFloat, languages: [String]?) throws -> [String: Any] {
        guard let executable = Bundle.main.executableURL,
              let data = ImageFile.encode(image, scale: scale, as: .png)
        else { throw PluginError("text recognition failed: could not prepare the image") }

        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.arguments = [argument] + (languages ?? [])
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Writing to a process that has died must be an error, not a signal
        // that ends Sunmao.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try process.run()
        } catch {
            throw PluginError("text recognition failed: \(error.localizedDescription)")
        }
        let limit = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
        defer { limit.cancel() }

        try? input.fileHandleForWriting.write(contentsOf: data)
        try? input.fileHandleForWriting.close()
        let answer = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()

        guard let result = try? JSONSerialization.jsonObject(with: answer) as? [String: Any] else {
            throw PluginError("text recognition failed: it ended without a result")
        }
        if let message = result["error"] as? String { throw PluginError(message) }
        return result
    }

    /// The other side: image on standard input, JSON on standard output.
    static func main(languages: [String]) -> Never {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        var result: [String: Any]
        do {
            guard let (image, _) = ImageFile.decode(data) else {
                throw PluginError("text recognition failed: the image could not be read")
            }
            result = try TextRecognizer.recognize(image, languages: languages.isEmpty ? nil : languages)
        } catch {
            result = ["error": error.localizedDescription]
        }
        FileHandle.standardOutput.write((try? JSONSerialization.data(withJSONObject: result)) ?? Data())
        exit(0)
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
