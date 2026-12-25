import AppKit
import ApplicationServices
import CoreGraphics
import Observation

/// A system permission the host holds on behalf of its plugins.
enum Permission: String, CaseIterable, Identifiable {
    case accessibility
    case screenRecording

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: L("Accessibility")
        case .screenRecording: L("Screen Recording")
        }
    }

    var reason: String {
        switch self {
        case .accessibility:
            L("Intercept and synthesize mouse and keyboard events, and move windows.")
        case .screenRecording:
            L("Capture the screen for screenshot plugins.")
        }
    }

    var symbolName: String {
        switch self {
        case .accessibility: "accessibility"
        case .screenRecording: "rectangle.dashed.badge.record"
        }
    }

    var isGranted: Bool {
        switch self {
        case .accessibility: AXIsProcessTrusted()
        case .screenRecording: CGPreflightScreenCaptureAccess()
        }
    }

    /// Triggers the system prompt. macOS shows it only once per signing
    /// identity; after that the user has to go through System Settings.
    func request() {
        switch self {
        case .accessibility:
            // Literal value of kAXTrustedCheckOptionPrompt, which is not
            // concurrency-safe to reference from Swift 6.
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
    }

    func openSettings() {
        let anchor = switch self {
        case .accessibility: "Privacy_Accessibility"
        case .screenRecording: "Privacy_ScreenCapture"
        }
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
        NSWorkspace.shared.open(url)
    }
}

@MainActor
@Observable
final class PermissionsModel {
    private(set) var granted: [Permission: Bool] = [:]

    init() {
        refresh()
    }

    func refresh() {
        for permission in Permission.allCases {
            let now = permission.isGranted
            if granted[permission] != now {
                granted[permission] = now
            }
        }
    }

    func isGranted(_ permission: Permission) -> Bool {
        granted[permission] ?? false
    }

    var missing: [Permission] {
        Permission.allCases.filter { !isGranted($0) }
    }

    var allGranted: Bool { missing.isEmpty }
}
