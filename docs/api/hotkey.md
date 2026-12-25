# sunmao.hotkey

System-wide keyboard shortcuts. They fire whichever app is in front, and the
app in front does not see the key press.

Manifest permission: `"hotkey"`. No macOS permission needed.

Users want to choose their own shortcuts. Declare each one as a setting of type
`hotkey` and use [`sunmao.settings.bindHotkey`](settings.md), which calls
`register` and follows the user's changes. Call `register` directly only for
hot keys that exist for a moment, such as `ctrl+escape` while something is on
screen.

## register(combo, callback) -> unregister

- `combo`: string, see [Key combos](#key-combos).
- `callback`: function, called without arguments each time the combo is
  pressed. Nothing is reported on release.
- Returns a function. Calling it removes the hot key; calling it again does
  nothing. Unloading the plugin removes all its hot keys.

```js
const unregister = sunmao.hotkey.register("ctrl+alt+t", () => {
  console.log("pressed");
});
// later: unregister();
```

Throws when:

- `combo must be a string`, `callback must be a function`
- `invalid key combo "...": ...` the message says what is wrong
- `hot key "..." needs cmd, ctrl or alt; only function keys work without`
- `hot key "..." is already registered by this plugin` / `by the plugin "id"`
- `hot key "..." is already taken by another app`
- `macOS refused the hot key "..." (error n)`

To carry on without the hot key, catch the error:

```js
try {
  sunmao.hotkey.register("cmd+shift+2", run);
} catch (error) {
  console.warn(error.message);
}
```

## Key combos

Zero or more modifiers and exactly one key, joined with `+`, key last.
Case-insensitive. Also used by [sunmao.input](input.md).

| | Names |
| --- | --- |
| Modifiers | `cmd`, `ctrl`, `alt` (or `opt`, `option`), `shift`, `fn` |
| Letters, digits | `a`-`z`, `0`-`9` |
| Function keys | `f1`-`f20` |
| Editing | `space`, `return` (or `enter`), `tab`, `escape` (or `esc`), `delete` (backspace), `forwarddelete` |
| Navigation | `left`, `right`, `up`, `down`, `home`, `end`, `pageup`, `pagedown` |
| Punctuation | `-` `=` `[` `]` `;` `'` `,` `.` `/` `\` `` ` `` |

Valid: `"cmd+shift+2"`, `"ctrl+alt+left"`, `"f5"`, `"cmd+/"`.

Name punctuation by its unshifted character: `?` is `"shift+/"`, `+` is
`"shift+="`. `command` and `control` are not accepted; write `cmd` and `ctrl`.

Names stand for key positions on the US layout. On another layout, `"cmd+q"`
is the key where a US keyboard has Q.

`fn` has no effect together with arrows, function keys, `home`, `end`,
`pageup`, `pagedown` and `forwarddelete`: `"fn+f5"` equals `"f5"`.

## Limits

- A hot key has `cmd`, `ctrl` or `alt`, unless the key is a function key. Bare
  keys and those with only `shift` are what people type, which a plugin with
  this permission is not to see.
- `register` detects another app only if that app claimed the combo
  exclusively, which few do. Otherwise both apps react.
- A combo that is also a macOS shortcut (System Settings > Keyboard >
  Keyboard Shortcuts) can be registered but may never fire. A warning is
  logged.
- On keyboards set to use F1, F2, etc. as media keys, the user has to hold fn
  to press `"f5"`.
- The user is still holding the modifiers when the callback runs. That does
  not affect `sunmao.input.key` and `type`, but `sunmao.input.click` acts like
  a click with those modifiers held.
