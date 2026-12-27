# Auto Input Source

A plugin for [Sunmao](https://github.com/shinyypig/Sunmao), a macOS menu bar app that runs
small plugins.

Switches between English and Chinese when you change apps, so that you do not type a command
in Chinese or a message in English first.

- Apps you list always start with the same language, whatever you used there before.
- All others go back to what you last used in them.
- Works with every input method in the input menu. With several for Chinese, it takes the one
  you used last.

## Settings

| Setting | Default |
| --- | --- |
| Always English in | Terminal, iTerm2, Ghostty, Warp, Visual Studio Code, Xcode |
| Always Chinese in | WeChat, QQ, Lark, Feishu, DingTalk, WeCom |
| Remember for other apps | On |

Tick the apps in a list of those on your Mac. An app can only be in one of the two lists.

## Good to know

- Have a plain English layout such as ABC turned on next to your Chinese input method. The
  English mode inside an input method, often on Shift, is neither seen nor changed.
- Spotlight and other panels that open over an app keep the input source of that app.
- macOS can remember a source per document itself: System Settings > Keyboard > Input Sources.
  Turn that off, or the two may disagree.

## Install

In Sunmao: Settings, the + below the list, then `shinyypig/sunmao-plugin-auto-input`.
Needs Sunmao 0.2.0 or later.

## Permissions

- `apps`: see which app is in front
- `inputSource`: see and switch the input source, not what you type

Which source you last used in which app is kept on your Mac. Nothing is sent anywhere.

## Development

This repository is a copy of [`plugins/auto-input`](https://github.com/shinyypig/Sunmao/tree/main/plugins/auto-input)
in the main repository. Please send issues and pull requests there.

## License

MIT
