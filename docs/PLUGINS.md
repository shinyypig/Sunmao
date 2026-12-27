# Writing a Sunmao plugin

This page is written for whoever writes the plugin, which is usually an AI
agent working from a one-sentence request. Read this page, then the pages
under [api/](api/) for the namespaces you need.

## What a plugin is

A folder with two files:

```
my-plugin/
  manifest.json
  main.js
```

`manifest.json`:

```json
{
  "id": "my-plugin",
  "name": "My Plugin",
  "version": "1.0.0",
  "apiVersion": 1,
  "description": "One sentence on what it does.",
  "icon": "bolt",
  "permissions": ["hotkey", "ui"],
  "hosts": ["api.example.com"],
  "settings": [
    { "key": "hotkey", "type": "hotkey", "title": "Run", "default": "ctrl+alt+r" }
  ]
}
```

| Field | Required | Meaning |
| --- | --- | --- |
| `id` | yes | Unique and stable. Lowercase letters, digits, `-` and `.`. Put your GitHub name in front if you publish it, as in `jane.window-tiler`: two plugins with the same id cannot be installed together. |
| `name` | yes | Shown to the user. |
| `version` | yes | Any string; semantic versions are customary. |
| `apiVersion` | yes | `1`. |
| `description` | no | Shown when the user reviews the plugin. |
| `author` | no | Who wrote it. Shown to the user. |
| `homepage` | no | An `https` address with more about the plugin. |
| `icon` | no | Name of an SF Symbol that stands for the plugin, such as `"bolt"`. A file `icon.png` in the folder takes precedence. |
| `main` | no | Entry script inside the folder. Defaults to `main.js`. |
| `permissions` | no | What the plugin needs, from the table below. |
| `hosts` | no | Host names `sunmao.http` may contact and `sunmao.apps.open` may open: exact, or `*.example.com`. |
| `links` | no | Addresses of apps `sunmao.apps.open` may open, without parameters: `wemeet://page/inmeeting`. |
| `bluetooth` | no | Services of Bluetooth devices `sunmao.bluetooth` may talk to, as full UUIDs. |
| `settings` | no | What the user can change, see [Settings](#settings). |

Ask for the permissions the plugin needs and no others. The user reads the
list before enabling the plugin, and a plugin that later asks for more is
disabled until the user approves it again.

## Settings

Anything a user might want to change is a setting, especially every hot key.
Do not write "change this line" comments: users do not edit `main.js`.

Declare settings in the manifest, as above. Sunmao shows a control for each
and stores the values. There are seven types: `secret`, `toggle`, `text`, `number`,
`select`, `apps` and `hotkey`. In `main.js`:

```js
// Follows the user's choice; no hot key while the setting is empty.
sunmao.settings.bindHotkey("hotkey", run);

function run() {
  // Read settings where they are used, so that changes apply at once.
  sunmao.ui.hud(sunmao.settings.get("message"));
}

// Only for what does not read the setting anew, such as a running timer.
sunmao.settings.onChange("minutes", restartTimer);
```

Give every setting a default that works, so that the plugin is useful before
anyone opens its settings. The details are in
[api/settings.md](api/settings.md).

## Where it runs

`main.js` runs once when the plugin is loaded, in JavaScriptCore: modern
JavaScript, but not a browser and not Node. There is no `window`,
`document`, `fetch`, `require`, `import`, file system or process access.
What exists:

- the language itself, including `Promise`, `async`/`await`, `JSON`, `Intl`
- `console.log/info/warn/error/debug`
- `setTimeout`, `setInterval`, `clearTimeout`, `clearInterval`
- `sunmao`, the host API

Register what the plugin reacts to (hot keys, gestures, timers, clipboard
changes) at the top level of `main.js` and return. The plugin stays loaded
and its callbacks are called later. Keep every callback short: JavaScript
that runs for more than 10 seconds without returning is interrupted, and a
plugin that does so three times in a row is stopped.

State in variables is lost when the plugin reloads. Use `sunmao.storage`
for anything that should survive. A changed setting does not reload the
plugin.

## Languages

Write every text in English, in the manifest and in the script. Translations are
optional, one file per language in the plugin's folder, from the English text to
the other. `locales/zh-Hans.json`:

```json
{ "Show history": "显示历史", "{count} items": "{count} 项" }
```

The host uses them for the name, the description and the settings by itself. In
the script, `sunmao.translate("{count} items", { count: 3 })` looks up a text and
fills in the values. `sunmao.language` is `"en"` or `"zh-Hans"`; the plugin reloads
when the user changes it. Texts without a translation stay in English.

## The host API

| Namespace | Permission | What it does | macOS permission |
| --- | --- | --- | --- |
| `sunmao.plugin` | none | `{id, name, version}` of this plugin | |
| `sunmao.language`, `sunmao.translate` | none | See [Languages](#languages) | |
| [`sunmao.settings`](api/settings.md) | none | The values of the plugin's settings: `get`, `all`, `set`, `onChange`, `bindHotkey` | |
| [`sunmao.storage`](api/storage.md) | none | Persistent key-value store: `get`, `set`, `remove`, `keys` | |
| [`sunmao.image`](api/image.md) | none | Save and release image handles | |
| [`sunmao.apps`](api/apps.md) | `apps` | Running apps, switching and starting, opening web pages and app links | |
| [`sunmao.bluetooth`](api/bluetooth.md) | `bluetooth` | Connect paired devices and exchange bytes with a service they offer | Bluetooth |
| [`sunmao.inputSource`](api/input-source.md) | `inputSource` | See and switch the keyboard layout or input method | |
| [`sunmao.power`](api/power.md) | `power` | Keep the Mac awake | |
| [`sunmao.selection`](api/selection.md) | `selection` | Read the text selected in any app | Accessibility |
| [`sunmao.gesture`](api/gesture.md) | `gesture` | Trackpad taps and swipes with N fingers | |
| [`sunmao.hotkey`](api/hotkey.md) | `hotkey` | Global keyboard shortcuts | |
| [`sunmao.input`](api/input.md) | `input` | Synthesize mouse and keyboard input | Accessibility |
| [`sunmao.screenshot`](api/screenshot.md) | `screenshot`; `screen` | Let the user pick a region, window or display; capture without asking | Screen Recording |
| [`sunmao.ocr`](api/ocr.md) | `ocr` | Recognize text in an image | |
| [`sunmao.clipboard`](api/clipboard.md) | `clipboardWrite`; `clipboard` | Write to the clipboard; also read and watch it | |
| [`sunmao.window`](api/window.md) | `window` | Find, move, resize and focus windows | Accessibility |
| [`sunmao.ui`](api/ui.md) | `ui` | HUD, card, picker, shelf of cards, pinned images, menu bar items, color picker | |
| [`sunmao.http`](api/http.md) | `http` | HTTPS requests to the declared hosts | |
| [`sunmao.notify`](api/notify.md) | `notify` | User notifications | Notifications |

Conventions that hold everywhere:

- A function that finishes later returns a Promise.
- A function that registers something returns a function that undoes it.
  Everything is undone automatically when the plugin unloads.
- Options are one trailing object with named fields.
- Coordinates are in points, origin at the top left of the main display,
  y pointing down. Frames are `{x, y, width, height}`.
- Images are handles, `{type: "image", id, width, height, scale}`, passed
  between namespaces. They are valid until the plugin reloads.
- Errors have a `message`, always in English, for the log. Show
  `error.userMessage` to the user: it is in their language where there is a
  translation. The ones to expect in ordinary use also have a `code`, which
  never changes: `accessibility-missing`, `screen-recording-missing`, `busy`,
  `clip-missing`, `clipboard-denied`, `keychain`,
  `no-app`, `bluetooth-missing`, `unreachable`. Do not compare messages.
- Errors say what was wrong and, where possible, how to fix it. Using a
  namespace the manifest does not list throws an error naming the
  permission to add.

Within one `apiVersion`, functions, options and fields are only added, never
removed or changed. Ignore fields you do not know. A plugin that uses something
newer than the user's Sunmao can check for it: `if (sunmao.power) ...`.

[sunmao.d.ts](sunmao.d.ts) has all of it in one file, as TypeScript definitions.
Check a plugin against it before running it; this finds misspelled functions,
wrong arguments, and missing or unused permissions:

```bash
node Scripts/check-plugins.js path/to/my-plugin
```

It needs Node.js, and TypeScript: `npm install -g typescript`, or the one inside
Visual Studio Code.

## Installing and publishing

The + below the list in Sunmao's settings installs a plugin from a folder,
or from GitHub: `owner/repository`, the address of a repository, or the
address of a folder in one (`.../tree/main/plugins/my-plugin`). To publish a
plugin, push it to a public repository with `manifest.json` at the top level.

Installing makes a copy, without `.git`. Symbolic links, more than 2,000
files or more than 50 MB are refused. A plugin with the same `id` is replaced
after asking; its settings and data stay, but it has to be enabled again, and
saved `secret` settings are deleted if the new one lists other hosts, links or
Bluetooth services. The
Remove button in a plugin's overview deletes its settings, data and log too.

## Developing

1. Put the folder, or a symlink to it, in
   `~/Library/Application Support/Sunmao/Plugins/`.
2. Enable it in Sunmao's Plugins window. New plugins start disabled.
3. Edit and save. The plugin reloads within a second.
4. Read `~/Library/Logs/Sunmao/<id>.log`. Everything from `console`, every
   uncaught error with its line number, and every unhandled promise
   rejection goes there. Messages are cut after 16,000 characters, and lines
   beyond 500 a second are left out. The level chosen in the settings only filters what
   the window shows; the file always has every line the plugin logs.

Check the log after every change. A plugin that fails to load shows an
error state in the Plugins window and the reason in the log.

## Examples

Each of these is a complete plugin in a few dozen lines:

- [`hello`](../plugins/hello): the minimum.
- [`middle-click`](../plugins/middle-click): gesture and input; subscribes
  again when a setting changes.
- [`screenshot`](../plugins/screenshot): a hot key setting, the screenshot
  interface with annotations, clipboard, saving a file.
- [`clipboard-history`](../plugins/clipboard-history): clipboard, storage,
  shelf, paste; reads settings where they are used.
- [`window-snap`](../plugins/window-snap): swipes on title bars, one hot
  key setting per action, and windows.
- [`menubar-weather`](../plugins/menubar-weather): http, timer, menu bar item;
  fetches again when a setting changes.
- [`auto-input`](../plugins/auto-input): apps, input sources, and storage that
  remembers a choice per app.
- [`sony-xm6`](../plugins/sony-xm6): Bluetooth, a menu that follows a device,
  and a protocol with an allow list. Longer than the others.
