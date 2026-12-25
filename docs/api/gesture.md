# sunmao.gesture

Multi-finger taps on the built-in trackpad and on Magic Trackpads.

Manifest permission: `"gesture"`. No macOS permission needed.

## onTap({fingers = 3}, callback) -> unsubscribe

- `fingers`: whole number from 1 to 5, default 3. Only taps with exactly this
  many fingers count.
- `callback`: function, called with `{fingers, x, y}` when the last finger
  lifts. `x`, `y` is the pointer's position, in global points with the origin
  at the top left of the main display, the same as in
  [sunmao.input](input.md).
- Returns a function. Calling it ends the subscription; calling it again does
  nothing. Unloading the plugin ends all its subscriptions.

The options come first and cannot be left out; pass `{}` for the defaults.

```js
const unsubscribe = sunmao.gesture.onTap({ fingers: 3 }, ({ x, y }) => {
  sunmao.input.click({ button: "middle", x, y }); // also needs "input"
});
```

Throws:

- `options must be an object, e.g. {fingers: 3}`
- `fingers must be a whole number from 1 to 5`
- `callback must be a function`
- `trackpad gestures are not available on this version of macOS`

## What counts as a tap

All fingers land within 0.1 s of each other, move less than 4 mm, and are off
the trackpad within 0.25 s. The trackpad must be empty before and after.
Scrolls, swipes, pinches, long presses and anything done while a palm or
another finger rests on the trackpad are ignored, and so is pressing the
trackpad until it clicks.

There is no double-tap event: two quick taps call the callback twice.

## Limits

- The tap is observed, not intercepted: macOS still acts on it. A two-finger
  tap is a secondary click by default, and a one-finger tap a click if "Tap to
  click" is on. Three fingers conflict with "Look up & data detectors" set to
  "Tap with Three Fingers" (System Settings > Trackpad) and with three-finger
  drag (System Settings > Accessibility > Pointer Control > Trackpad Options).
  Tell the user to turn these off.
- A trackpad connected while Sunmao is running is picked up within about 15
  seconds.
- Without a trackpad, `onTap` succeeds and the callback is never called.
- Magic Mouse surfaces may also report taps.
- Only taps are available: no swipes, pinches or raw touches.
