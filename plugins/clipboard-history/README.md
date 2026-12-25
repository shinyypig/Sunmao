# Clipboard History

A plugin for [Sunmao](https://github.com/shinyypig/Sunmao), a macOS menu bar app that runs
small plugins.

Remembers the texts, images and files you copied. A hot key shows them as cards; click one to paste it.

![Clipboard history cards](https://raw.githubusercontent.com/shinyypig/Sunmao/main/docs/images/en/shelf.jpg)

- Search works for words inside pictures too; recognition happens on your Mac.
- Space previews a card, ⌘-click selects several to paste together, Keep Open leaves the cards on screen for pasting one after another.
- Copies that password managers mark as secret are never remembered. The history is stored unencrypted on your Mac and deleted after 30 days, except pinned cards.

## Settings

<img src="https://raw.githubusercontent.com/shinyypig/Sunmao/main/docs/images/en/settings.jpg" width="600" alt="Settings">

| Setting | Default |
| --- | --- |
| Show history | ⌘⇧V |
| Paste after choosing | on |
| Always paste without formatting | off |
| Items to keep | 200 |
| Keep for | 30 days |
| Recognize text in images | on |
| Ignore copies from |  |

## Install

In Sunmao: Settings, the + below the list, then `shinyypig/sunmao-plugin-clipboard-history`.

## Permissions

- `clipboard`: read and write the clipboard
- `hotkey`: global keyboard shortcuts
- `input`: press keys and click for you (macOS: Accessibility)
- `ocr`: recognize text in pictures
- `ui`: show its own interface

## Development

This repository is a copy of [`plugins/clipboard-history`](https://github.com/shinyypig/Sunmao/tree/main/plugins/clipboard-history)
in the main repository. Please send issues and pull requests there.

## License

MIT
