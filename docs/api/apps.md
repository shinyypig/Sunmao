# sunmao.apps

The apps that are running, switching between them, and opening web pages.

Manifest permission: `"apps"`. No macOS permission needed.

An app is `{name, bundleId, pid, active, hidden}`. `bundleId` identifies it for
good, such as `"com.apple.Safari"`, and can be `null` for odd ones; `active` and
`hidden` are as of the call.

## frontmost() -> app | null

The app the user is working in.

```js
if (sunmao.apps.frontmost()?.bundleId === "com.apple.Terminal") return;
```

## list() -> [app]

The running apps that show in the Dock, in no particular order.

## activate(bundleId) -> Promise<app>

Brings an app to the front, and starts it if it is not running.

```js
await sunmao.apps.activate("com.apple.Notes");
```

Rejects with `no app with the bundle id "..." is installed` or
`the app could not be opened: ...`.

## hide(bundleId) -> boolean

Hides an app's windows, like Command-H. Returns `false` if it is not running or
is hidden already. Together with `activate` this makes a switch:

```js
const { bundleId } = sunmao.apps.frontmost() ?? {};
if (bundleId === notes) sunmao.apps.hide(notes);
else sunmao.apps.activate(notes);
```

## onActivate(callback) -> unsubscribe

Calls `callback(app)` whenever another app comes to the front.

## open(url) -> Promise<void>

Opens a web page in the user's browser. The same rules as for
[`sunmao.http`](http.md) apply: https, and only hosts listed under `hosts` in the
manifest, because an address can carry data away just as well as a request.

Throws the errors of `fetch` about the URL; rejects with
`could not open the URL: ...`.

## Limits

- There is no way to quit an app or to open files.
