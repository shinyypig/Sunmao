# sunmao.window

Find, move and focus windows of other apps.

Manifest: `"permissions": ["window"]`. The user must also have granted
Sunmao the Accessibility permission. Without it every function throws
`Accessibility permission is not granted to Sunmao`,
`code` `"accessibility-missing"`.

All functions are synchronous and throw on failure.

Coordinates are in points, with the origin at the top left of the main
screen and y pointing down. Screens to the left of or above the main one have
negative coordinates. A frame is `{x, y, width, height}`.

A window is a plain object, a snapshot that does not update:

```js
{
  id: 1234,                         // stable while the window exists
  app: "Safari",
  bundleId: "com.apple.Safari",     // null if the process has none
  pid: 501,
  title: "Example",                 // "" if unknown
  frame: { x: 0, y: 30, width: 1200, height: 800 }
}
```

## focused() -> window | null

The focused window of the frontmost app. `null` if that app has no window, or
is Sunmao itself. `id` is `0` in the rare case that the window cannot be
identified; it can then not be passed to other functions.

```js
const window = sunmao.window.focused();
if (window) console.log(window.app, window.title);
```

Throws `the window's app is not responding`.

## list() -> [window]

The normal windows on screen, front to back. Leaves out minimized windows,
windows of hidden apps and on other Spaces, menus, floating panels and
Sunmao's own windows. Some apps have invisible helper windows that do show
up, usually without a title.

```js
const safari = sunmao.window.list().find((w) => w.bundleId === "com.apple.Safari");
```

It may have to ask each app for its window titles, so avoid calling it many
times a second.

## at(x, y) -> window | null

The frontmost window under a point in global coordinates, or `null` where there
is none or it is one of Sunmao's own. It has one more field than the others:

- `titleBar`: whether the point is on the window's title bar, including a
  toolbar or tabs merged with it. Always `false` in full screen. Worked out from
  the position of the close button; without one, the top 28 points count.

```js
const { x, y } = sunmao.input.position(); // needs "input"
const window = sunmao.window.at(x, y);
```

Throws `x must be a number`, `y must be a number`, and the errors of `setFrame`
about finding the window.

## minimize(window)

Minimizes a window into the Dock. `focus(window)` brings it back.

```js
sunmao.window.minimize(sunmao.window.focused());
```

Throws `the window cannot be minimized`, and the errors of `setFrame` about
finding the window.

## setFrame(window, frame)

Moves and resizes a window. `window` is an object from `focused()` or
`list()`, or its `id`. `frame` needs all four fields; width and height must be
greater than 0.

```js
const window = sunmao.window.focused();
if (window) sunmao.window.setFrame(window, { ...window.frame, x: 0, y: 30 });
```

Apps may adjust the size, for example to a minimum or to whole lines of text,
without an error. Read the window again if the exact result matters.

Throws:

- `window must be a window from focused() or list(), or its id`
- `frame must be {x, y, width, height}, all numbers`, `frame width and height
  must be greater than 0`
- `there is no window with id N; it may have been closed`
- `window N cannot be controlled; it may be on another Space`
- `the window is in full screen and cannot be moved`
- `the window cannot be moved`, `the window cannot be resized` (a window with
  a fixed size has then already been moved)
- `the window's app is not responding`, `the window was closed`

## animate(window, frame, {duration = 0.2}) -> Promise<void>

Like `setFrame`, but the window glides there. `duration` is in seconds, from 0
to 2; 0 moves it at once. Moves at once as well if the user has turned on Reduce
Motion. A newer `animate` or `setFrame` for the same window takes over, and the
promise of the older one then resolves early.

```js
await sunmao.window.animate(window, { x: 0, y: 40, width: 800, height: 600 });
```

Smoothness is up to the app: one that is slow to redraw at a new size shows
fewer steps. Moving without resizing is always smooth.

Throws `duration must be a number of seconds from 0 to 2` and the argument errors
of `setFrame`; rejects with its other errors.

## preview(frame, {from, symbol})

Shows a translucent rectangle where a window is about to go, above all windows.
Calling it again moves the rectangle; `preview(null)` fades it out. It goes by
itself after 10 seconds, or when the plugin unloads.

- `from`: frame to grow from when no preview is showing yet, usually the
  window's.
- `symbol`: name of an SF Symbol to show in the middle.

```js
sunmao.window.preview({ x: 0, y: 40, width: 900, height: 1100 }, { from: window.frame });
sunmao.window.preview(null);
```

There is one preview for all plugins; the latest one wins. Throws the errors of
`setFrame` about the frame, also for `from`, and `symbol must be the name of an
SF Symbol`.

## focus(window)

Brings a window to the front and gives it keyboard focus, restoring it if it
is minimized. `window` is an object or an `id`, as in `setFrame`.

```js
const mail = sunmao.window.list().find((w) => w.app === "Mail");
if (mail) sunmao.window.focus(mail);
```

Throws the same errors about `window` as `setFrame`, and `the window could not
be raised` or `the window's app could not be brought to the front`. The switch
takes a moment: `focused()` right after it may still return the old window.

## screens() -> [{index, main, frame, visibleFrame}]

The connected screens. The one with the menu bar comes first and has
`main: true`. `visibleFrame` is `frame` without the menu bar and the Dock.

```js
const main = sunmao.window.screens().find((screen) => screen.main);
console.log(main.visibleFrame.width);
```

`focused()` and `screens()` can throw `Sunmao is busy, try again`.

## Limits

- No events for windows opening, moving or closing.
- Windows cannot be closed or moved to another Space.
- An app that does not answer blocks the call for about a second before it
  throws.
