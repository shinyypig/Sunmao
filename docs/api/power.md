# sunmao.power

Keeps the Mac awake.

Manifest permission: `"power"`. No macOS permission needed.

## keepAwake({display = true, duration}) -> release

- `display`: boolean. `true` keeps the screen on as well; `false` only the Mac
  itself, while the screen may go dark.
- `duration`: seconds, up to 86400. Without it, until released.
- Returns a function that lets the Mac sleep again. Calling it twice does
  nothing. Unloading the plugin releases everything.

```js
const release = sunmao.power.keepAwake({ duration: 3600 });
// later: release();
```

Several can be active at once; the Mac may sleep when the last one is gone.

Throws `duration must be in seconds, more than 0 and at most 86400`,
`display must be true or false`, and
`macOS refused to stay awake (error n)`.

## Limits

- Only sleep from inactivity is prevented, not closing the lid or choosing Sleep.
- The plugin is not told when `duration` is over; use `setTimeout` for that.
