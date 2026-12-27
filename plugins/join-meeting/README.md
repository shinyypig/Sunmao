# Join Meeting

A plugin for [Sunmao](https://github.com/shinyypig/Sunmao), a macOS menu bar app that runs
small plugins.

Copy an invitation to a meeting, and a button to join it appears in the menu bar.

- Knows the links of Tencent Meeting (VooV), Feishu (Lark) and Zoom.
- If the invitation says when the meeting is, the button comes back shortly before it starts.
- With several meetings at once, the button opens a list.
- Opens the meeting app directly. If it is not installed, or a Tencent Meeting invitation has
  no meeting number, the link opens in your browser.

## Settings

| Setting | Default |
| --- | --- |
| Show the button for (minutes) | 15 |

## Install

In Sunmao: Settings, the + below the list, then `shinyypig/sunmao-plugin-join-meeting`.
Needs Sunmao 0.2.0 or later.

## Permissions

- `clipboard`: see what you copy, to find invitations
- `apps`: open the meeting, only in the apps and on the sites of the services above
- `ui`: the button in the menu bar

Only links, topics and times of meetings are kept, on your Mac, until the meeting is over or
you join it. Nothing is sent anywhere.

## Development

This repository is a copy of [`plugins/join-meeting`](https://github.com/shinyypig/Sunmao/tree/main/plugins/join-meeting)
in the main repository. Please send issues and pull requests there.

## License

MIT
