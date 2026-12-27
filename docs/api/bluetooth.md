# sunmao.bluetooth

Paired Bluetooth devices: connect them, and exchange bytes with a service they
offer (RFCOMM, on Bluetooth Classic). What the bytes mean is up to the plugin.
Bluetooth Low Energy is not supported.

Manifest: `"permissions": ["bluetooth"]`, and the services the plugin talks to,
as full UUIDs:

```json
{ "permissions": ["bluetooth"], "bluetooth": ["956c7b26-d49a-4ba8-b03f-b17d393cb6e2"] }
```

A plugin sees only paired devices that offer one of them. The user sees the list
before enabling the plugin.

The first call from any plugin makes macOS ask the user whether Sunmao may use
Bluetooth. Promises settle after they answer, and reject with code
`bluetooth-missing` if they decline.

## devices() -> Promise<[{id, name, connected, output, battery}]>

- `id`: stands for the device in the other functions. Stays the same.
- `connected`: to this Mac.
- `output`: the Mac's sound goes there.
- `battery`: in percent, `null` if macOS does not know it. `onChange` does not
  report changes.

A device that has just been connected for the first time can be missing until
macOS knows its services; `onChange` is called then.

## onChange(callback) -> undo

Calls `callback`, without arguments, when a device connects or disconnects, or
the Mac's sound goes elsewhere. Ask for `devices()` again. It is also called for
devices the plugin does not see.

## connect(id) -> Promise<void>

Connects the device if it is not connected, and sends the Mac's sound there. Can
take several seconds. Rejects with code `unreachable` if the device does not
answer.

## disconnect(id) -> Promise<void>

Does nothing if it is not connected.

## open(id, {service, onData, onClose}) -> Promise<number>

Opens a channel to a service of a connected device and resolves with its number.

- `service`: the UUID, as in the manifest.
- `onData(bytes)`: gets an array of numbers from 0 to 255. Bytes arrive in pieces
  of any length: a message can be split, and several can come together.
- `onClose()`: optional, called when the channel closes by itself.

Rejects with code `unreachable` if the device refuses, often because it allows
one channel and something else, such as an app on a phone, has it. An attempt
that got no answer keeps the device busy for up to 20 seconds; until then a new
one rejects.

```js
const [device] = (await sunmao.bluetooth.devices()).filter((one) => one.connected);
const channel = await sunmao.bluetooth.open(device.id, {
  service: "956c7b26-d49a-4ba8-b03f-b17d393cb6e2",
  onData: (bytes) => console.log(bytes),
  onClose: () => console.log("closed"),
});
sunmao.bluetooth.send(channel, [0x3e, 0x01, 0x3c]);
```

## send(channel, bytes)

At most 65,536 bytes, each a whole number from 0 to 255. Throws `the channel is
closed`. That it returns does not mean the device got them.

Send only what you know to be harmless: a device may take the wrong bytes for a
command to reset itself.

## close(channel)

`onClose` is not called. Closing twice is fine. A plugin can have at most 5
channels, and all are closed when it unloads.
