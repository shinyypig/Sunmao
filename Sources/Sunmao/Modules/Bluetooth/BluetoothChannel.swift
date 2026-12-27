import Foundation
import IOBluetooth

/// One RFCOMM channel: bytes in both directions.
///
/// Many devices accept a single one. macOS may complete an attempt that was
/// given up long ago, and that channel would block the device until it
/// disconnects. So an attempt stays here until its end is known.
@MainActor
final class BluetoothChannel: NSObject, IOBluetoothRFCOMMChannelDelegate {
    private enum State { case new, opening, open, closed }

    private static let openTimeout: TimeInterval = 10
    private static let longestWait: TimeInterval = 20
    /// Those macOS may still call, by the address of the device.
    private static var active: [ObjectIdentifier: (channel: BluetoothChannel, address: String)] = [:]

    private var state = State.new
    private var channel: IOBluetoothRFCOMMChannel?
    private var opened: ((Result<Void, Error>) -> Void)?
    private nonisolated(unsafe) let onData: ([UInt8]) -> Void
    private nonisolated(unsafe) let onClose: () -> Void

    /// `onClose` is called when the channel was open and closes by itself.
    nonisolated init(onData: @escaping ([UInt8]) -> Void, onClose: @escaping () -> Void) {
        self.onData = onData
        self.onClose = onClose
    }

    func open(on device: IOBluetoothDevice, number: BluetoothRFCOMMChannelID,
              _ completion: @escaping (Result<Void, Error>) -> Void) {
        guard state == .new else { return completion(.failure(PluginError("the channel is closed"))) }
        let address = device.addressString ?? ""
        guard !Self.active.values.contains(where: { $0.address == address && $0.channel.state != .open }) else {
            return completion(.failure(PluginError("an earlier attempt to open a channel has not ended yet")))
        }
        state = .opening
        opened = completion
        Self.active[ObjectIdentifier(self)] = (self, address)

        // Not the synchronous one, which would stop the main thread and gives
        // no channel to close when it fails.
        var handle: IOBluetoothRFCOMMChannel?
        let status = device.openRFCOMMChannelAsync(&handle, withChannelID: number, delegate: self)
        if let handle { channel = handle }
        guard status == kIOReturnSuccess, channel != nil else { return fail(status) }
        // Then nobody tells.
        if channel?.isOpen() == true { return succeed() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.openTimeout) { [weak self] in
            if self?.state == .opening { self?.fail(kIOReturnTimeout) }
        }
    }

    func send(_ bytes: [UInt8]) {
        guard state == .open, let channel else { return }
        let size = max(Int(channel.getMTU()), 1)
        for start in stride(from: 0, to: bytes.count, by: size) {
            var part = Array(bytes[start..<min(start + size, bytes.count)])
            guard channel.writeAsync(&part, length: UInt16(part.count), refcon: nil) == kIOReturnSuccess else {
                return closedByItself()
            }
        }
    }

    func close() {
        guard state != .closed else { return }
        let wasOpen = state == .open
        state = .closed
        opened = nil
        letGo(after: wasOpen ? 0 : Self.longestWait)
    }

    private func succeed() {
        guard state == .opening else { return }
        state = .open
        opened?(.success(()))
        opened = nil
    }

    private func fail(_ status: IOReturn) {
        guard state == .opening else { return }
        state = .closed
        let completion = opened
        opened = nil
        letGo(after: channel == nil ? 0 : status == kIOReturnTimeout ? Self.longestWait : 3)
        completion?(.failure(PluginError.channelRefused(status)))
    }

    private func closedByItself() {
        guard state == .open else { return }
        close()
        onClose()
    }

    private func letGo(after delay: TimeInterval) {
        channel?.close()
        guard delay > 0 else { return forget() }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.forget() }
    }

    private func forget() {
        channel?.setDelegate(nil)
        channel?.close()
        channel = nil
        Self.active[ObjectIdentifier(self)] = nil
    }

    // MARK: From IOBluetooth, on the thread that opened the channel: the main one

    nonisolated func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        MainActor.assumeIsolated {
            guard state == .opening else {
                // Given up in the meantime.
                if error == kIOReturnSuccess { channel?.close() } else { forget() }
                return
            }
            guard error == kIOReturnSuccess else { return fail(error) }
            succeed()
        }
    }

    nonisolated func rfcommChannelData(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int
    ) {
        guard let dataPointer, dataLength > 0 else { return }
        let bytes = Array(UnsafeRawBufferPointer(start: dataPointer, count: dataLength))
        MainActor.assumeIsolated {
            if state == .open { onData(bytes) }
        }
    }

    nonisolated func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        MainActor.assumeIsolated {
            switch state {
            case .opening: fail(kIOReturnNotOpen)
            case .open: closedByItself()
            case .new, .closed: break
            }
            forget()
        }
    }
}
