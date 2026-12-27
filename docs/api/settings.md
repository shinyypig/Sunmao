# sunmao.settings

The values of the settings a plugin declares in its manifest. The host draws
the controls in the plugin's settings and stores what the user chooses; the
plugin reads the values and is told when one changes.

Always available, no manifest permission needed. `bindHotkey` also needs
`"hotkey"`.

Anything a user might want to change is a setting, especially every hot key.

## Declaring settings

`settings` in `manifest.json` is an array, shown in this order:

```json
{
  "settings": [
    { "key": "hotkey", "type": "hotkey", "title": "Show list", "default": "ctrl+alt+l" },
    { "key": "sound", "type": "toggle", "title": "Play a sound", "default": true },
    { "key": "city", "type": "text", "title": "City", "placeholder": "Berlin" },
    { "key": "maxItems", "type": "number", "title": "Items to keep", "default": 50, "min": 1, "max": 500 },
    { "key": "fingers", "type": "select", "title": "Fingers", "options": [3, 4] },
    {
      "key": "unit",
      "type": "select",
      "title": "Unit",
      "options": [
        { "value": "celsius", "title": "Celsius" },
        { "value": "fahrenheit", "title": "Fahrenheit" }
      ],
      "default": "celsius"
    }
  ]
}
```

| `type` | Control | Value | Default if none is given |
| --- | --- | --- | --- |
| `toggle` | switch | boolean | `false` |
| `text` | text field | string | `""` |
| `number` | number field | number, not necessarily whole | `0` |
| `select` | menu | the value of one of the `options` | the first option |
| `apps` | list of the installed apps to tick | sorted array of bundle ids | `[]` |
| `secret` | password field | string, `""` for none | always `""` |
| `hotkey` | shortcut recorder | [key combo](hotkey.md#key-combos) string, `""` for none | `""` |

| Field | Types | Meaning |
| --- | --- | --- |
| `key` | all, required | The name the plugin reads the value by. Unique within the plugin. |
| `type` | all, required | One of the types above. |
| `title` | all, required | The label next to the control. |
| `description` | all | A longer explanation under the control. |
| `default` | all but `secret` | The value until the user chooses another. Must fit the type. |
| `options` | `select`, required | Not empty. Each entry is a bare value, which is then also its title, or `{"value", "title"}`. Values are strings, numbers or booleans. |
| `min`, `max` | `number` | Limits, both included. A value beyond them is moved to the nearest one. |
| `step` | `number` | How much one step of the control changes the value. Values between steps are allowed. |
| `placeholder` | `text`, `secret` | Shown while the field is empty. |

A mistake keeps the plugin from loading, with one of these errors:

- `manifest.json: every setting needs a "key" string`
- `manifest.json: two settings use the key "..."`
- `manifest.json: setting "...": ...`, followed by
  - `"type" must be one of toggle, text, number, select, hotkey, apps, secret`
  - `needs a "title" string`
  - `a select needs an "options" array`, `"options" must not be empty`,
    `each option must be a string, a number, or {"value", "title"}`
  - `"default" must be a boolean, a number, a string or an array of strings`
  - `a secret cannot have a default: the manifest is public`
  - `the default does not fit the type ...`
  - `the default must be one of the options`
  - `"min" must be a number` (likewise `max`, `step`)
  - `"min" is greater than "max"`, `"step" must be greater than 0`
  - `the default is outside "min" and "max"`

Not checked: `description` or `placeholder` of the wrong type is ignored, and
an invalid key combo as the default of a hotkey only shows when it is
registered.

### Secrets

Use `secret` for passwords, tokens and API keys. The value is kept in the user's
login keychain instead of a file, and the settings page never shows it again. The
plugin reads it with `get` like any other setting and can store one itself with
`set`. Never write it to the log or to `sunmao.storage`.

```json
{ "key": "token", "type": "secret", "title": "API key", "placeholder": "sk-..." }
```

### Apps

Use `apps` instead of asking for names of apps in a `text` setting. The user ticks
them in a list with icons and a search field.

```json
{ "key": "ignored", "type": "apps", "title": "Ignore", "default": ["com.apple.Terminal"] }
```

```js
const { bundleId } = sunmao.apps.frontmost() ?? {}; // needs "apps"
if (sunmao.settings.get("ignored").includes(bundleId)) return;
```

Ids of apps that are not installed are allowed, also in the default. They stay in the
value and are not shown.

## get(key) -> boolean | number | string | [string]

The current value: what the user chose, otherwise the default. Never
`undefined`, so no fallback is needed.

```js
const limit = sunmao.settings.get("maxItems");
```

Read a setting where it is used, not once at the top of `main.js`: then a
change takes effect without any further code.

Throws `key must be a string` or
`unknown setting "...": declare it under "settings" in manifest.json`.

## all() -> {key: value}

The current values of all settings, as a copy. Without those of type `secret`,
so that logging the settings does not log a password; read them with `get`.

```js
const { city, unit } = sunmao.settings.all();
```

## set(key, value)

Changes a setting, as if the user had done it. Seldom needed: use it when the
plugin offers the choice in a place of its own, such as a menu bar item. For
state that is not a setting use [sunmao.storage](storage.md).

```js
sunmao.settings.set("unit", "fahrenheit");
```

Numbers beyond `min` or `max` are moved to the limit. Setting the default
value is the same as resetting the setting.

Throws the errors of `get`, and:

- `value must be a boolean, a number, a string or an array of strings`
- `value does not fit the setting "..." (...)`: wrong type, or not one of the
  options

## onChange(key, callback) -> unsubscribe, onChange(callback) -> unsubscribe

Calls `callback(value)` after the setting `key` changed or, without a key,
`callback(key, value)` after any setting changed (`callback(key)` for a `secret`). Call the returned function
to stop.

Needed only for what does not read the setting anew each time: timers,
subscriptions, things on screen.

```js
let timer = null;
function start() {
  clearInterval(timer);
  timer = setInterval(refresh, sunmao.settings.get("minutes") * 60 * 1000);
}
start();
sunmao.settings.onChange("minutes", start);
```

- It is not called for the value at the time of subscribing.
- It is called for the plugin's own `set` too, after the running code has
  returned, but not when the value stays the same.
- Several changes can follow each other quickly while the user is editing. If
  reacting is expensive, such as a request to a server, wait for a pause with
  `setTimeout`, and do not delete the user's data because of a value that may
  still be incomplete.

Throws `unknown setting "..."...` or `callback must be a function`.

## bindHotkey(key, callback) -> unbind

Registers the key combo in the `hotkey` setting `key` with
[sunmao.hotkey](hotkey.md), and registers the new one whenever the user
changes it. `callback` is called without arguments each time the combo is
pressed. The returned function removes the hot key and stops following the
setting. Needs the permission `"hotkey"`.

```js
sunmao.settings.bindHotkey("hotkey", () => {
  sunmao.ui.hud("Pressed"); // also needs "ui"
});
```

Use this instead of `sunmao.hotkey.register`, which would keep the old combo
until the plugin reloads.

- While the setting is empty there is no hot key. That is a normal choice of
  the user, not an error.
- If the combo cannot be registered, because it is invalid, already taken, or
  the permission is missing, it does not throw: it logs
  `setting "...": <the error of register>`, and there is no hot key until the
  setting changes. One bad combo therefore does not affect the others.
- A combo that could not be registered is tried again whenever another
  setting of the plugin changes, so two settings can swap combos without one
  of them being cleared first.

Throws `unknown setting "..."...` or `callback must be a function`.

## Choosing default hot keys

Avoid combos macOS uses itself, such as `cmd+shift+3` to `cmd+shift+6`
(screenshots), `ctrl` with an arrow (Mission Control) and `cmd+space`
(Spotlight), and those nearly every app uses, such as `cmd` with a letter.
`ctrl+alt` or `cmd+shift` with a key are good starting points. When there is
no obvious combo, leave the default out and let the user record one.

## Where values are kept

The host keeps them in
`~/Library/Application Support/Sunmao/Data/<id>/settings.json`, apart from
[sunmao.storage](storage.md): neither sees the other, and clearing the storage
does not touch the settings. They survive reloads and updates of the plugin.

- Only values that differ from the default are stored. If a new version of the
  plugin changes a default, users who never changed the setting get the new one.
- A stored value that no longer fits the manifest, such as an option that was
  removed, is ignored and the default is used.
- Renaming a `key` loses the user's choice.
- The file is plain text. Only `secret` settings are kept elsewhere, in the
  keychain.
