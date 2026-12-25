import AppKit
import SwiftUI

struct PermissionsView: View {
    let model: PermissionsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Permissions"))
                    .font(.title2.bold())
                Text(L("Sunmao holds these permissions once, so individual plugins never have to ask."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                ForEach(Permission.allCases) { permission in
                    PermissionRow(permission: permission, granted: model.isGranted(permission))
                    if permission != Permission.allCases.last {
                        Divider()
                    }
                }
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))

            Text(L("Screen Recording only takes effect after Sunmao is relaunched."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 480)
        .task {
            // The system gives no notification when a permission changes.
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct PermissionRow: View {
    let permission: Permission
    let granted: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: permission.symbolName)
                .font(.title2)
                .frame(width: 32)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title)
                    .font(.headline)
                Text(permission.reason)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if granted {
                Label(L("Granted"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                VStack(spacing: 4) {
                    Button(L("Grant…")) { permission.request() }
                        .buttonStyle(.borderedProminent)
                    Button(L("Open Settings")) { permission.openSettings() }
                        .buttonStyle(.link)
                        .font(.footnote)
                }
            }
        }
        .padding(12)
    }
}

@MainActor
final class PermissionsWindowController {
    private let model: PermissionsModel
    private var window: NSWindow?

    init(model: PermissionsModel) {
        self.model = model
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        window.present()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: PermissionsView(model: model)))
        window.title = "Sunmao"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        window.whenClosed { [weak self] in self?.window = nil }
        return window
    }
}
