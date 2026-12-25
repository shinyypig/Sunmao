import Foundation
import JavaScriptCore
import UserNotifications

/// `sunmao.notify`: system notifications.
///
///     sunmao.notify.show({title, body, sound}) -> Promise<void>
///
/// macOS asks the user once whether Sunmao may send notifications. That
/// happens on the first `show`, when the user can tell why.
final class NotifyModule: HostModule {
    static let name = "notify"
    static let permission: String? = "notify"

    private let context: PluginContext

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        // Invalid arguments reject as well, so that `.catch` sees them.
        namespace.setFunction("show") { [unowned self] arguments in
            self.context.makePromise(in: JSContext.current()) { settle in
                do {
                    self.show(try self.makeContent(arguments), settle)
                } catch {
                    settle(.failure(error))
                }
            }
        }
    }

    private func makeContent(_ arguments: [JSValue]) throws -> UNNotificationContent {
        guard let options = arguments.value(at: 0), options.isObject else {
            throw PluginError("show expects an object: {title, body, sound}")
        }
        func string(_ name: String) throws -> String {
            guard let value = options.objectForKeyedSubscript(name), !value.isUndefined, !value.isNull else { return "" }
            guard value.isString else { throw PluginError("\(name) must be a string") }
            return value.toString()
        }
        let title = try string("title")
        let body = try string("body")
        guard !title.isEmpty || !body.isEmpty else {
            throw PluginError("title or body must be a non-empty string")
        }

        // Every notification carries Sunmao's icon, so the plugin's name has
        // to say who is speaking.
        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? context.manifest.name : title
        content.subtitle = title.isEmpty ? "" : context.manifest.name
        content.body = body
        content.threadIdentifier = context.id
        if options.objectForKeyedSubscript("sound")?.toBool() == true {
            content.sound = .default
        }
        return content
    }

    private func show(_ content: UNNotificationContent, _ settle: @escaping (Result<Any?, Error>) -> Void) {
        // UNUserNotificationCenter raises an Objective-C exception when the
        // process is not an app bundle, as under `swift run`.
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else {
            settle(.failure(PluginError("notifications need Sunmao to run from its app bundle")))
            return
        }
        let center = UNUserNotificationCenter.current()
        NotificationPresenter.install(in: center)

        let deliver = { [context] in
            guard context.isAlive else { return }
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(request) { error in
                if let error {
                    settle(.failure(PluginError("could not show the notification: \(error.localizedDescription)")))
                } else {
                    settle(.success(nil))
                }
            }
        }
        let denied = PluginError(
            "notifications are turned off for Sunmao: allow them in System Settings > Notifications > Sunmao")

        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .denied:
                settle(.failure(denied))
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                    if granted {
                        deliver()
                    } else if let error, (error as? UNError)?.code != .notificationsNotAllowed {
                        settle(.failure(PluginError("could not ask to send notifications: \(error.localizedDescription)")))
                    } else {
                        settle(.failure(denied))
                    }
                }
            default:
                deliver()
            }
        }
    }
}

/// Without a delegate, macOS drops notifications that arrive while Sunmao is
/// the active app, for example while its window is open.
private final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    private static let shared = NotificationPresenter()

    static func install(in center: UNUserNotificationCenter) {
        if center.delegate == nil { center.delegate = shared }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
