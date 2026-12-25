<img src="docs/icon.png" width="96" alt="">

# Sunmao 榫卯

A native macOS menu bar host that holds system permissions once and runs
small plugins on top of them. Plugins are meant to be written by an AI from
a one-sentence request: a screenshot shortcut, a three-finger tap as middle
click, and so on.

The name comes from 榫卯 (mortise and tenon): the host is the mortise,
plugins are tenons, and they fit together without nails.

> Status: early and largely untested on real hardware. The host, the plugin
> runtime and the first set of host modules exist; expect rough edges.

## What it does

- Finds plugins in `~/Library/Application Support/Sunmao/Plugins`, shows
  what each one asks for, and runs the ones you enable.
- Installs plugins from a folder or a GitHub address, and removes them
  together with their data.
- Reloads a plugin when its files change, and logs everything it prints or
  throws to `~/Library/Logs/Sunmao/`.
- Keeps a misbehaving plugin from stalling the Mac: each plugin runs on its
  own queue and a script that does not return is interrupted.
- Gives plugins a small API: trackpad gestures, hot keys, synthesized
  input, screenshots, OCR, clipboard, selected text, windows, apps, keeping
  the Mac awake, HTTP to declared hosts, notifications, and a few interface
  building blocks. [docs/sunmao.d.ts](docs/sunmao.d.ts) has all of it.

To write a plugin, or to have an AI write one, start at
[docs/PLUGINS.md](docs/PLUGINS.md).

## Plugins

Install one with the + in Sunmao's settings, by the name of its repository:

| Plugin | Repository |
| --- | --- |
| Clipboard History | [`shinyypig/sunmao-plugin-clipboard-history`](https://github.com/shinyypig/sunmao-plugin-clipboard-history) |
| Screenshot | [`shinyypig/sunmao-plugin-screenshot`](https://github.com/shinyypig/sunmao-plugin-screenshot) |
| Window Snap | [`shinyypig/sunmao-plugin-window-snap`](https://github.com/shinyypig/sunmao-plugin-window-snap) |
| Middle Click | [`shinyypig/sunmao-plugin-middle-click`](https://github.com/shinyypig/sunmao-plugin-middle-click) |
| Menu Bar Weather | [`shinyypig/sunmao-plugin-menubar-weather`](https://github.com/shinyypig/sunmao-plugin-menubar-weather) |
| Hello | [`shinyypig/sunmao-plugin-hello`](https://github.com/shinyypig/sunmao-plugin-hello) |

Their source is in [plugins/](plugins/); `Scripts/publish-plugins.sh` copies it
to those repositories.

## Design

- Pure native: Swift, AppKit and SwiftUI, system frameworks only, no
  third-party dependencies.
- Plugins are JavaScript running in the system's JavaScriptCore. They have
  no access to the system except through the host API, and each plugin
  declares the permissions it needs in a manifest.
- Reading raw trackpad touches uses Apple's private MultitouchSupport
  framework, loaded at run time. Two smaller things are private too:
  `_AXUIElementGetWindow`, to tell which window is which, and
  `JSContextGroupSetExecutionTimeLimit`, to interrupt scripts. Any of them can
  break with a macOS update.
- Distributed outside the Mac App Store, because the sandbox rules out
  most of what the host does.

## Permissions

| Permission | Why |
| --- | --- |
| Accessibility | Synthesize mouse and keyboard events, move windows |
| Screen Recording | Capture the screen for screenshot plugins |

## Build

Requires macOS 26 or later and a Swift 6.2+ toolchain. The Command Line
Tools are enough; Xcode is not required.

```bash
Scripts/build-app.sh
open build/Sunmao.app
```

### Signing

macOS ties granted permissions to the app's code signature. Signed ad-hoc,
the app loses its permissions on every rebuild. To keep them, create a code
signing certificate in your keychain (Keychain Access → Certificate
Assistant → Create a Certificate, type "Code Signing") named `Sunmao Dev`,
or point the script at an existing one:

```bash
SUNMAO_SIGN_IDENTITY="My Certificate" Scripts/build-app.sh
```

## License

MIT
