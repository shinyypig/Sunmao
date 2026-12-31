<div align="center">
<img src="docs/icon.png" width="128" alt="Sunmao">

# Sunmao 榫卯

**One small app for all the little Mac tools.**<br>
It holds the system permissions once; plugins, written by you or by an AI, do the rest.

<a href="https://github.com/shinyypig/Sunmao/releases"><img src="https://img.shields.io/badge/Download-for_macOS-447a72?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS"></a>

<img src="https://img.shields.io/badge/macOS-26%2B-447a72?style=flat-square" alt="macOS: 26+">
<img src="https://img.shields.io/badge/Swift-6.2%2B-f05138?style=flat-square" alt="Swift: 6.2+">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2f4550?style=flat-square" alt="MIT"></a>

English · [简体中文](README.zh-CN.md)

</div>

![Clipboard cards and the plugin panel](docs/images/en/hero.jpg)

A screenshot tool, a clipboard history, a window tiler, a middle click for the
trackpad: each is usually an app of its own, with its own menu bar icon, its own
permissions and its own updates. In Sunmao each is a plugin, a folder with a few
dozen lines of JavaScript that you can read, change, or have an AI write from one
sentence.

The name is 榫卯, mortise and tenon: the joint that holds without nails.

> [!NOTE]
> This is an early preview. Expect rough edges, and please report them.

## Features

- **Permissions once.** Accessibility and Screen Recording go to Sunmao, not to a
  dozen apps.
- **You decide per plugin.** Each lists what it needs, and which hosts it may
  contact. If it asks for more later, it is off until you agree.
- **Made for AI.** The whole API is [one file of type definitions](docs/sunmao.d.ts),
  and a checker finds mistakes before the plugin runs.
- **Instant.** Save a file and the plugin reloads. Nothing to compile.
- **Light and native.** Swift, AppKit and SwiftUI, no dependencies. About 25 MB
  of memory and next to no CPU when idle, measured with four plugins running.
- **English and 简体中文**, light and dark.

## A look at the plugins

### Clipboard History

Press <kbd>⇧</kbd><kbd>⌘</kbd><kbd>V</kbd>. Search finds words inside pictures
too, recognized on your Mac.

![Clipboard history cards](docs/images/en/shelf.jpg)

### Window Snap

Swipe with two fingers on a title bar. A preview shows where the window goes, and
it moves when you lift your fingers.

![Swiping a window to the left half, then maximizing it](docs/images/en/snap.gif)

### Screenshot

Press <kbd>⇧</kbd><kbd>⌘</kbd><kbd>2</kbd>, then double-click a window to copy it,
or click it to draw on it first.

<img src="docs/images/en/editor.jpg" width="720" alt="Drawing on a screenshot">

### All plugins

| Plugin | What it does | Install as |
| --- | --- | --- |
| **Clipboard History** | Texts, images and files you copied, as searchable cards | [`shinyypig/sunmao-plugin-clipboard-history`](https://github.com/shinyypig/sunmao-plugin-clipboard-history) |
| **Screenshot** | Capture a window or an area, draw on it, save or copy | [`shinyypig/sunmao-plugin-screenshot`](https://github.com/shinyypig/sunmao-plugin-screenshot) |
| **Window Snap** | Swipe on a title bar to tile, maximize or minimize | [`shinyypig/sunmao-plugin-window-snap`](https://github.com/shinyypig/sunmao-plugin-window-snap) |
| **Middle Click** | Three-finger click for a middle click | [`shinyypig/sunmao-plugin-middle-click`](https://github.com/shinyypig/sunmao-plugin-middle-click) |
| **Auto Input Source** | English or Chinese input by app, switched for you | [`shinyypig/sunmao-plugin-auto-input`](https://github.com/shinyypig/sunmao-plugin-auto-input) |
| **Join Meeting** | Copy an invitation to Tencent Meeting, Feishu or Zoom, join with one click | [`shinyypig/sunmao-plugin-join-meeting`](https://github.com/shinyypig/sunmao-plugin-join-meeting) |
| **Sony WH-1000XM6** | Battery, noise control and equalizer of the headphones in the menu bar | [`shinyypig/sunmao-plugin-sony-xm6`](https://github.com/shinyypig/sunmao-plugin-sony-xm6) |
| **Menu Bar Weather** | The temperature in the menu bar | [`shinyypig/sunmao-plugin-menubar-weather`](https://github.com/shinyypig/sunmao-plugin-menubar-weather) |
| **Hello** | The smallest plugin, to start from | [`shinyypig/sunmao-plugin-hello`](https://github.com/shinyypig/sunmao-plugin-hello) |

## Install

You need macOS 26 or later on a Mac with Apple silicon.

1. Download `Sunmao-<version>.dmg` from the [releases](https://github.com/shinyypig/Sunmao/releases).
2. Open it and drag Sunmao onto Applications.
3. Open Sunmao from Applications. **The first time, macOS refuses**, because the
   preview is not notarized by Apple. Click **Done**, go to System Settings →
   Privacy & Security, scroll down, and click **Open Anyway** next to Sunmao.

You do that once per download. If you would rather not trust a file from the
internet, [build it yourself](#build-it-yourself). To check the file, compare
`shasum -a 256 Sunmao-<version>.dmg` with the `.sha256` file of the release.

On the first start Sunmao shows which permissions it can use:

| Permission | For |
| --- | --- |
| Accessibility | pressing keys and clicking, moving windows, reading selected text |
| Screen Recording | screenshots |

macOS asks for Bluetooth only once a plugin uses it.

### Build it yourself

This takes a Swift 6.2 toolchain. Apple's Command Line Tools
are enough (`xcode-select --install`); Xcode is not required.

```bash
git clone https://github.com/shinyypig/Sunmao.git
cd Sunmao
Scripts/build-app.sh
open build/Sunmao.app
```

<details>
<summary><b>Keep the permissions when you build again</b></summary>

macOS ties permissions to the app's signature. Without a certificate the app is
signed ad-hoc, and every build has to be allowed anew. To avoid that, create a
certificate in Keychain Access (Certificate Assistant → Create a Certificate, type
"Code Signing") named `Sunmao Dev`, or use one you have:

```bash
SUNMAO_SIGN_IDENTITY="My Certificate" Scripts/build-app.sh
```

</details>

## Using it

1. Click the icon in the menu bar, then the gear.
2. Press **+** below the list and enter the name of a plugin's repository, such as
   `shinyypig/sunmao-plugin-window-snap`, or choose a folder.
3. Read what the plugin asks for, then switch it on.

After that, a click on a plugin's icon in the panel switches it on and off.

<p>
<img src="docs/images/en/review.jpg" width="49%" alt="What a plugin may do">
<img src="docs/images/en/settings.jpg" width="49%" alt="Settings of a plugin">
</p>

## Write a plugin

A plugin is a `manifest.json` and a `main.js`. This one reads the text in any part
of the screen:

```json
{
  "id": "grab-text",
  "name": "Grab Text",
  "version": "1.0.0",
  "apiVersion": 1,
  "permissions": ["clipboardWrite", "hotkey", "ocr", "screenshot", "ui"],
  "settings": [
    { "key": "hotkey", "type": "hotkey", "title": "Grab text", "default": "ctrl+alt+t" }
  ]
}
```

```js
sunmao.settings.bindHotkey("hotkey", async () => {
  const image = await sunmao.screenshot.select();
  if (!image) return;
  const { text } = await sunmao.ocr.recognize(image);
  sunmao.image.release(image);
  sunmao.clipboard.writeText(text);
  sunmao.ui.hud("Copied");
});
```

To have an AI write one, give it [docs/PLUGINS.md](docs/PLUGINS.md) and
[docs/sunmao.d.ts](docs/sunmao.d.ts) along with your wish. Put the folder into
`~/Library/Application Support/Sunmao/Plugins/` and it appears in the settings.

## Questions

**Is it safe to install somebody's plugin?**
Plugins have no access to files, processes or the network except through Sunmao,
which allows only what you approved. Within that they can do harm: one that may
read the clipboard and contact a host can send what you copy there. Read the list,
and the code; it is short.

**Does Sunmao itself go online?**
Only when you ask it to: to install a plugin from GitHub, or to look for a new
version with the button on the About page. It never checks by itself.

**A plugin does nothing.**
Its Log tab in the settings says why. Most often a macOS permission is missing.

**Why is it not in the App Store?**
The sandbox forbids most of what Sunmao does.

**Can a macOS update break it?**
Parts of it. Trackpad gestures use the private MultitouchSupport framework;
matching windows (`_AXUIElementGetWindow`) and interrupting stuck scripts
(`JSContextGroupSetExecutionTimeLimit`) use private functions.

**How do I remove it?**
Quit Sunmao and delete the app, `~/Library/Application Support/Sunmao` and
`~/Library/Logs/Sunmao`. Removing plugins in the settings first also deletes
passwords they saved in the keychain.

## Contributing

Issues and pull requests are welcome, for the plugins too: their source is in
[plugins/](plugins/), and `Scripts/publish-plugins.sh` copies it to their own
repositories. Before you send a change:

```bash
swift build
node Scripts/check-plugins.js        # needs Node.js and TypeScript
python3 Scripts/check-translations.py
```

## License

[MIT](LICENSE)

## Links

[LINUX DO](https://linux.do), a Chinese community for developers
