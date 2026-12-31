# sunmao.gesture

Multi-finger taps and swipes on the built-in trackpad and on Magic Trackpads.

Manifest permission: `"gesture"`. No macOS permission needed, except for
`press`.

## onTap({fingers = 3, count = 1, maxDuration = 0.7, maxMovement = 8, press = false}, callback) -> unsubscribe

- `fingers`: whole number from 1 to 5, default 3. Only taps with exactly this
  many fingers count.
- `count`: 1, or 2 for a double tap, with no more than 0.35 s between the taps.
  A single-tap subscription still gets both taps of a double tap.
- `maxDuration`: seconds from the first finger landing to the last one lifting,
  from 0.1 to 2, default 0.7.
- `maxMovement`: how far a finger may get from where it landed, in millimetres
  on the trackpad, from 1 to 30, default 8.
- `press`: default false. With `true` the fingers work like a click in macOS:
  - Pressing the trackpad down calls the callback at once, whatever
    `maxDuration` is, and macOS and apps do not get the click.
  - Tapping counts only while "Tap to click" is on (System Settings >
    Trackpad).

  Needs `count` 1 and the macOS permission Accessibility; without the permission
  presses stay clicks.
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

The limits apply to this subscription only: others, in this plugin or another,
can judge the same touch differently.

People tap differently, so offer the limits as
[settings](settings.md), with a few named choices rather than raw numbers. To
apply a change, subscribe again and end the old subscription; see
[`middle-click`](../../plugins/middle-click).

Throws:

- `options must be an object, e.g. {fingers: 3}`
- `fingers must be a whole number from 1 to 5`
- `count must be 1 or 2`
- `maxDuration must be a number of seconds from 0.1 to 2`
- `maxMovement must be a number of millimetres from 1 to 30`
- `press must be true or false`
- `press needs count 1`
- `callback must be a function`
- `trackpad gestures are not available on this version of macOS`

## What counts as a tap

All fingers land within 0.15 s of each other, move no more than `maxMovement`,
and are off the trackpad within `maxDuration`. The trackpad must be empty
before and after.
Scrolls, swipes, pinches, long presses and anything done while a palm or
another finger rests on the trackpad are ignored, and so is pressing the
trackpad until it clicks, unless `press` is set.

A relaxed three-finger tap lasts 0.2 to 0.55 s and moves up to about 5 mm. A
larger `maxDuration` also accepts slow taps, but reports fingers that were only
resting for a moment; a larger `maxMovement` starts to accept short swipes.

Without `count: 2`, two quick taps call the callback twice.

## onSwipe({fingers = 2, minDistance = 15, onUpdate}, callback) -> unsubscribe

- `fingers`: whole number from 2 to 5, default 2. Exactly this many.
- `minDistance`: how far the fingers have to go, in millimetres on the
  trackpad, from 5 to 60, default 15.
- `onUpdate`: optional function, called while the fingers are down with the same
  fields as `callback` whenever `direction` changes. It says what lifting now
  would do; `direction` is `null` when that is nothing, and always at the end of
  a touch that had one. Use it to show the user what is about to happen, for
  example with [`sunmao.window.preview`](window.md).
- `callback`: function, called with `{fingers, direction, x, y}` when the fingers
  have left the trackpad, if they ended up that far from where they started.
  Sliding back before lifting therefore cancels. `direction` is `"left"`,
  `"right"`, `"up"` or `"down"`: the way the fingers move, whatever the
  scrolling direction is set to. `x`, `y` is the pointer's position.
- Returns a function that ends the subscription, like `onTap`.

```js
sunmao.gesture.onSwipe({ fingers: 2 }, ({ direction, x, y }) => {
  const window = sunmao.window.at(x, y); // also needs "window"
  if (window?.titleBar && direction === "down") sunmao.window.minimize(window);
});
```

All fingers have to move the same way, clearly along one axis. Pinches,
dragging with the trackpad pressed, and touches where one finger stays behind
are ignored. Fingers may rest before they move.

macOS acts on swipes too: two fingers scroll and go back in browsers, three or
four switch Spaces. **Two-finger swipes therefore happen all the time.** Only
react to them under a condition, such as the pointer being on a title bar.

Throws like `onTap`, and:

- `fingers must be a whole number from 2 to 5`
- `onUpdate must be a function`
- `minDistance must be a number of millimetres from 5 to 60`

## When gestures are not recognized

While the level of the Host Log in Sunmao's settings is set to Debug, Sunmao
logs the measurements of every touch there and to
`~/Library/Logs/Sunmao/host.log`, with the verdict for the limits in use:

```
gesture: 3 finger(s), 820 ms, moved 2.1 mm, 95 frames: not a tap (longer than 700 ms)
```

## Limits

- Gestures are observed, not intercepted, except with `press`:
  macOS still acts on them. A two-finger
  tap is a secondary click by default, and a one-finger tap a click if "Tap to
  click" is on. Three fingers conflict with "Look up & data detectors" set to
  "Tap with Three Fingers" (System Settings > Trackpad) and with three-finger
  drag (System Settings > Accessibility > Pointer Control > Trackpad Options).
  Tell the user to turn these off.
- A trackpad connected while Sunmao is running is picked up within a second
  or two.
- Without a trackpad, subscribing succeeds and the callback is never called.
- Magic Mouse surfaces may also report gestures.
- Only taps and swipes are available: no pinches or raw touches.
