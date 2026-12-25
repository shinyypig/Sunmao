# Join Meeting

A plugin for [Sunmao](https://github.com/shinyypig/Sunmao), a macOS menu bar app that runs
small plugins.

Copy an invitation to a meeting, and a button to join it appears in the menu bar.

- Knows the links of Tencent Meeting (VooV), Feishu (Lark) and Zoom.
- If the invitation says when the meeting is, the button comes back shortly before it starts.
- With several meetings at once, the button opens a list.
- The link opens in your browser, which then starts the meeting app. The browser may ask first.

## Settings

| Setting | Default |
| --- | --- |
| Show the button for (minutes) | 15 |

## Install

In Sunmao: Settings, the + below the list, then `shinyypig/sunmao-plugin-join-meeting`.

## Permissions

- `clipboard`: see what you copy, to find invitations
- `apps`: open the link, only for the sites of the services above
- `ui`: the button in the menu bar

Only links, topics and times of meetings are kept, on your Mac, until the meeting is over or
you join it. Nothing is sent anywhere.

## Development

This repository is a copy of [`plugins/join-meeting`](https://github.com/shinyypig/Sunmao/tree/main/plugins/join-meeting)
in the main repository. Please send issues and pull requests there.

## License

MIT
