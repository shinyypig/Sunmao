import AppKit

// Started by Sunmao itself, see TextRecognitionProcess.
if CommandLine.arguments.dropFirst().first == TextRecognitionProcess.argument {
    TextRecognitionProcess.main(languages: Array(CommandLine.arguments.dropFirst(2)))
}

// Top-level code runs on the main thread.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
