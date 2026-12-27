import Foundation
import JavaScriptCore

/// `sunmao.bluetooth`: paired devices that offer a service the manifest
/// declares, and byte channels to that service.
///
///     sunmao.bluetooth.devices() -> Promise<[{id, name, connected, output}]>
///     sunmao.bluetooth.onChange(callback) -> undo
///     sunmao.bluetooth.connect(id) -> Promise<void>
///     sunmao.bluetooth.disconnect(id) -> Promise<void>
///     sunmao.bluetooth.open(id, {service, onData, onClose}) -> Promise<number>
///     sunmao.bluetooth.send(channel, bytes)
///     sunmao.bluetooth.close(channel)
final class BluetoothModule: HostModule {
    static let name = "bluetooth"
    static let permission: String? = "bluetooth"

    private static let maxChannels = 5
    private static let maxBytes = 65536

    private struct Channel {
        let connection: BluetoothChannel
        let onData: JSValue
        let onClose: JSValue?
    }

    private let context: PluginContext
    private let owner = UUID()
    private let services: [String]
    private var observers: [Int: JSValue] = [:]
    private var channels: [Int: Channel] = [:]
    private var nextID = 1

    init(context: PluginContext) {
        self.context = context
        services = (context.manifest.bluetooth ?? []).map { $0.lowercased() }
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("devices") { [unowned self] _ in
            promise { services, settle in
                settle(.success(BluetoothDevices.shared.list(offering: services).map(\.description)))
            }
        }
        namespace.setFunction("connect") { [unowned self] arguments in
            let id = try arguments.string(at: 0, "id")
            return promise { services, settle in
                BluetoothDevices.shared.connect(id, offering: services) { settle($0.map { nil }) }
            }
        }
        namespace.setFunction("disconnect") { [unowned self] arguments in
            let id = try arguments.string(at: 0, "id")
            return promise { services, settle in
                settle(Result { try BluetoothDevices.shared.disconnect(id, offering: services) }.map { nil })
            }
        }
        namespace.setFunction("onChange") { [unowned self] arguments in
            let callback = try arguments.function(at: 0, "callback")
            return self.observe(callback)
        }
        namespace.setFunction("open") { [unowned self] arguments in try self.open(arguments) }
        namespace.setFunction("send") { [unowned self] arguments in
            let id = Int(try arguments.number(at: 0, "channel"))
            let bytes = try Self.bytes(arguments.value(at: 1))
            guard let channel = self.channels[id] else { throw PluginError("the channel is closed") }
            DispatchQueue.main.async { channel.connection.send(bytes) }
            return nil
        }
        namespace.setFunction("close") { [unowned self] arguments in
            let id = Int(try arguments.number(at: 0, "channel"))
            guard let channel = self.channels.removeValue(forKey: id) else { return nil }
            DispatchQueue.main.async { channel.connection.close() }
            return nil
        }
    }

    func teardown() {
        let open = channels.values.map(\.connection)
        channels.removeAll()
        observers.removeAll()
        DispatchQueue.main.async { [owner] in
            BluetoothDevices.shared.removeObserver(owner)
            open.forEach { $0.close() }
        }
    }

    /// Runs `work` on the main thread once the user has allowed Bluetooth.
    private func promise(
        _ work: @escaping @MainActor (_ services: [String], _ settle: @escaping (Result<Any?, Error>) -> Void) -> Void
    ) -> JSValue {
        context.makePromise(in: JSContext.current()) { [services] settle in
            DispatchQueue.main.async {
                BluetoothAccess.request { allowed in
                    guard allowed else { return settle(.failure(PluginError.bluetoothMissing)) }
                    work(services, settle)
                }
            }
        }
    }

    private func observe(_ callback: JSValue) -> Any {
        let id = nextID
        nextID += 1
        observers[id] = callback
        if observers.count == 1 {
            let changed: () -> Void = { [weak self, context] in
                context.perform { self?.observers.values.forEach { $0.call(withArguments: []) } }
            }
            DispatchQueue.main.async { [owner, context] in
                BluetoothAccess.request { allowed in
                    guard allowed, context.isAlive else { return }
                    BluetoothDevices.shared.addObserver(owner, changed)
                }
            }
        }
        let undo: @convention(block) () -> Void = { [weak self] in
            guard let self, observers.removeValue(forKey: id) != nil, observers.isEmpty else { return }
            DispatchQueue.main.async { [owner] in BluetoothDevices.shared.removeObserver(owner) }
        }
        return undo
    }

    private func open(_ arguments: [JSValue]) throws -> Any? {
        let device = try arguments.string(at: 0, "id")
        let options = try UIOptions(arguments.value(at: 1), "options")
        guard let service = try options.string("service")?.lowercased() else { throw PluginError("service must be a string") }
        guard services.contains(service) else {
            throw PluginError("\"\(service.prefix(100))\" is not allowed: add it to \"bluetooth\" in manifest.json")
        }
        guard let onData = try options.function("onData") else { throw PluginError("onData must be a function") }
        let onClose = try options.function("onClose")
        guard channels.count < Self.maxChannels else {
            throw PluginError("a plugin can have at most \(Self.maxChannels) channels; close one first")
        }

        let id = nextID
        nextID += 1
        let connection = BluetoothChannel(
            onData: { [weak self, context] bytes in
                context.perform { self?.channels[id]?.onData.call(withArguments: [bytes.map(Int.init)]) }
            },
            onClose: { [weak self, context] in
                context.perform { self?.channels.removeValue(forKey: id)?.onClose?.call(withArguments: []) }
            })
        channels[id] = Channel(connection: connection, onData: onData, onClose: onClose)

        return promise { [weak self, context] services, settle in
            guard context.isAlive else { return }
            BluetoothDevices.shared.open(connection, to: device, service: service, offering: services) { result in
                if case .failure = result { context.perform { self?.channels.removeValue(forKey: id) } }
                settle(result.map { id })
            }
        }
    }

    private static func bytes(_ value: JSValue?) throws -> [UInt8] {
        guard let value, let length = value.objectForKeyedSubscript("length"), length.isNumber, !value.isString,
              length.toDouble() <= Double(maxBytes)
        else { throw PluginError("bytes must be an array of at most \(maxBytes) numbers") }
        return try (0..<Int(length.toInt32())).map {
            guard let item = value.objectAtIndexedSubscript($0), item.isNumber,
                  let byte = UInt8(exactly: item.toDouble())
            else { throw PluginError("bytes[\($0)] must be a whole number from 0 to 255") }
            return byte
        }
    }
}
