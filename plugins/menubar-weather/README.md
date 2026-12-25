# Menu Bar Weather

A plugin for [Sunmao](https://github.com/shinyypig/Sunmao), a macOS menu bar app that runs
small plugins.

Shows the current temperature in the menu bar, from Open-Meteo.

![The temperature in the menu bar](https://raw.githubusercontent.com/shinyypig/Sunmao/main/docs/images/en/weather.jpg)

- Contacts only `api.open-meteo.com`, with the coordinates from its settings. No account needed.

## Settings

| Setting | Default |
| --- | --- |
| Place | Berlin |
| Latitude | 52.52 |
| Longitude | 13.41 |
| Unit | Celsius |
| Refresh every (minutes) | 15 |

## Install

In Sunmao: Settings, the + below the list, then `shinyypig/sunmao-plugin-menubar-weather`.

## Permissions

- `http`: connect to the host above
- `ui`: show its own interface

## Development

This repository is a copy of [`plugins/menubar-weather`](https://github.com/shinyypig/Sunmao/tree/main/plugins/menubar-weather)
in the main repository. Please send issues and pull requests there.

## License

MIT
