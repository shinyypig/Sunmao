import Foundation
import IOKit.pwr_mgt
import JavaScriptCore

/// `sunmao.power`: keeps the Mac awake.
///
///     sunmao.power.keepAwake({display = true, duration}) -> release
final class PowerModule: HostModule {
    static let name = "power"
    static let permission: String? = "power"

    private static let maxDuration: TimeInterval = 24 * 60 * 60

    private let context: PluginContext
    private var assertions: Set<IOPMAssertionID> = []

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("keepAwake") { [unowned self] arguments in
            let options = try UIOptions(arguments.value(at: 0), "options")
            let display = try options.bool("display") ?? true
            let duration = try options.number("duration") ?? 0
            if options["duration"] != nil, duration <= 0 || duration > PowerModule.maxDuration {
                throw PluginError("duration must be in seconds, more than 0 and at most \(Int(PowerModule.maxDuration))")
            }

            var id: IOPMAssertionID = 0
            // The name shows up in Activity Monitor and `pmset -g assertions`.
            let status = IOPMAssertionCreateWithDescription(
                (display ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep) as CFString,
                "Sunmao: \(self.context.manifest.name)" as CFString, nil, nil, nil,
                duration, kIOPMAssertionTimeoutActionRelease as CFString, &id)
            guard status == kIOReturnSuccess else { throw PluginError("macOS refused to stay awake (error \(status))") }
            self.assertions.insert(id)

            let release: @convention(block) () -> Void = { [weak self] in
                if self?.assertions.remove(id) != nil { IOPMAssertionRelease(id) }
            }
            return JSValue(object: release, in: JSContext.current())
        }
    }

    func teardown() {
        for id in assertions { IOPMAssertionRelease(id) }
        assertions.removeAll()
    }
}
