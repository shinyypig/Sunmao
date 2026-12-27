import Foundation
import IOBluetooth

/// Paired devices, for all plugins. Use after `BluetoothAccess.request`.
///
/// Never goes away: IOBluetooth reports to it at any later time.
@MainActor
final class BluetoothDevices: NSObject {
    static let shared = BluetoothDevices()

    struct Device {
        let id: String
        let name: String
        let isConnected: Bool
        /// The Mac's sound goes there.
        let isOutput: Bool
        /// In percent, nil if macOS does not know.
        let battery: Int?

        var description: [String: Any] {
            ["id": id, "name": name, "connected": isConnected, "output": isOutput,
             "battery": battery ?? NSNull()]
        }
    }

    private static let connectTimeout: TimeInterval = 20

    private var observers: [UUID: () -> Void] = [:]
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var isReportScheduled = false
    /// Connected devices already asked what they offer, until they disconnect.
    private var asked: Set<String> = []
    private var connecting: [String: [(Result<Void, Error>) -> Void]] = [:]

    // MARK: What there is

    func list(offering services: [String]) -> [Device] {
        let output = SoundOutput.current
        return paired.filter { device in
            if offers(device, services) { return true }
            // macOS may not know yet. It tells once it does.
            if device.isConnected() { askForServices(device) }
            return false
        }.map { device in
            let id = device.addressString ?? ""
            return Device(id: id, name: device.name ?? id, isConnected: device.isConnected(),
                          isOutput: output.map { SoundOutput.belongs($0, to: id) } ?? false,
                          battery: battery(of: device))
        }
    }

    /// What macOS shows in its own menus. Not public, and 0 for unknown.
    private func battery(of device: IOBluetoothDevice) -> Int? {
        let key = "batteryPercentSingle"
        guard device.isConnected(), device.responds(to: NSSelectorFromString(key)),
              let percent = (device.value(forKey: key) as? NSNumber)?.intValue, (1...100).contains(percent)
        else { return nil }
        return percent
    }

    private var paired: [IOBluetoothDevice] {
        IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
    }

    private func offers(_ device: IOBluetoothDevice, _ services: [String]) -> Bool {
        services.contains { record(of: $0, on: device) != nil }
    }

    private func record(of service: String, on device: IOBluetoothDevice) -> IOBluetoothSDPServiceRecord? {
        guard var uuid = UUID(uuidString: service)?.uuid else { return nil }
        return device.getServiceRecord(for: IOBluetoothSDPUUID(bytes: &uuid, length: 16))
    }

    private func askForServices(_ device: IOBluetoothDevice) {
        guard let id = device.addressString, asked.insert(id).inserted else { return }
        _ = device.performSDPQuery(self)
    }

    @objc nonisolated func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        DispatchQueue.main.async { self.report() }
    }

    /// Only a device the plugin was told about.
    private func device(_ id: String, offering services: [String]) throws -> IOBluetoothDevice {
        guard let device = paired.first(where: { $0.addressString == id }), offers(device, services) else {
            throw PluginError("there is no paired device with this id")
        }
        return device
    }

    // MARK: Changes

    func addObserver(_ owner: UUID, _ changed: @escaping () -> Void) {
        observers[owner] = changed
        guard connectNotification == nil else { return }
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self, selector: #selector(connected(_:device:)))
        SoundOutput.onChange { [weak self] in self?.report() }
        paired.filter { $0.isConnected() }.forEach(watchForDisconnect)
    }

    func removeObserver(_ owner: UUID) {
        observers.removeValue(forKey: owner)
    }

    /// Several things change at once when a device connects.
    private func report() {
        guard !isReportScheduled else { return }
        isReportScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
            isReportScheduled = false
            observers.values.forEach { $0() }
        }
    }

    private func watchForDisconnect(_ device: IOBluetoothDevice) {
        guard let id = device.addressString, disconnectNotifications[id] == nil else { return }
        disconnectNotifications[id] = device.register(
            forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
    }

    @objc private func connected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        watchForDisconnect(device)
        report()
    }

    @objc private func disconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        notification.unregister()
        if let id = device.addressString {
            disconnectNotifications[id] = nil
            asked.remove(id)
        }
        report()
    }

    // MARK: Connecting

    /// Connects unless it is connected, and sends the Mac's sound there.
    func connect(_ id: String, offering services: [String], _ completion: @escaping (Result<Void, Error>) -> Void) {
        do {
            let device = try device(id, offering: services)
            if device.isConnected() { return SoundOutput.use(id) { completion(.success(())) } }
            connecting[id, default: []].append(completion)
            guard connecting[id]?.count == 1 else { return }
            guard device.openConnection(self) == kIOReturnSuccess else { return finishConnecting(id, false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.connectTimeout) { [self] in
                if connecting[id] != nil { finishConnecting(id, device.isConnected()) }
            }
        } catch {
            completion(.failure(error))
        }
    }

    @objc nonisolated func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        guard let id = device?.addressString else { return }
        DispatchQueue.main.async {
            self.finishConnecting(id, status == kIOReturnSuccess)
        }
    }

    private func finishConnecting(_ id: String, _ isConnected: Bool) {
        guard let waiting = connecting.removeValue(forKey: id) else { return }
        guard isConnected else { return waiting.forEach { $0(.failure(PluginError.deviceUnreachable)) } }
        SoundOutput.use(id) { waiting.forEach { $0(.success(())) } }
    }

    func disconnect(_ id: String, offering services: [String]) throws {
        let device = try device(id, offering: services)
        guard device.isConnected() else { return }
        guard device.closeConnection() == kIOReturnSuccess else {
            throw PluginError("macOS could not disconnect the device")
        }
    }

    // MARK: Channels

    func open(
        _ channel: BluetoothChannel, to id: String, service: String, offering services: [String],
        _ completion: @escaping (Result<Void, Error>) -> Void
    ) {
        do {
            let device = try device(id, offering: services)
            // Opening one would connect the device, which is not what was asked for.
            guard device.isConnected() else { throw PluginError("the device is not connected") }
            var number: BluetoothRFCOMMChannelID = 0
            guard let record = record(of: service, on: device),
                  record.getRFCOMMChannelID(&number) == kIOReturnSuccess
            else { throw PluginError("the device does not offer this service") }
            channel.open(on: device, number: number) { [self] result in
                // The number may be out of date.
                if case .failure = result, device.isConnected() { askForServices(device) }
                completion(result)
            }
        } catch {
            completion(.failure(error))
        }
    }
}
