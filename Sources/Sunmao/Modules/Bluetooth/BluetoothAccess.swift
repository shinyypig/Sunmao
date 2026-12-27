import CoreBluetooth
import Foundation

/// The macOS permission to use Bluetooth.
///
/// Asked for before anything else is done. A channel that is opened while the
/// prompt is still on screen can come up later without anyone knowing, and
/// then blocks the device for everybody.
@MainActor
enum BluetoothAccess {
    private static var asking: Prompt?

    static func request(_ completion: @escaping @MainActor (Bool) -> Void) {
        // macOS ends an app that uses Bluetooth without a reason in its
        // Info.plist, such as a build that is run outside its bundle.
        guard Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil else {
            return completion(false)
        }
        switch CBManager.authorization {
        case .allowedAlways: completion(true)
        case .denied, .restricted: completion(false)
        default:
            let prompt = asking ?? Prompt()
            prompt.waiting.append(completion)
            asking = prompt
            prompt.show()
        }
    }

    @MainActor
    private final class Prompt: NSObject, CBCentralManagerDelegate {
        var waiting: [@MainActor (Bool) -> Void] = []
        private var manager: CBCentralManager?

        /// Creating a manager is what makes macOS ask.
        func show() {
            if manager == nil { manager = CBCentralManager(delegate: self, queue: .main) }
        }

        nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
            MainActor.assumeIsolated {
                guard CBManager.authorization != .notDetermined, asking === self else { return }
                asking = nil
                waiting.forEach { $0(CBManager.authorization == .allowedAlways) }
            }
        }
    }
}
