# sunmao.screenshot

Captures the screen. Results are image handles; see [image.md](image.md).

- Manifest: `"permissions": ["screenshot"]` for what the user picks each time:
  `capture`, `select`, `selectRegion` and `selectWindow`. `fullScreen` and
  `region`, which take a picture without the user noticing, need `"screen"`,
  which includes the rest.
- System permission: Screen Recording, granted to Sunmao by the user

Every function returns a Promise. Invalid arguments throw immediately, before
a promise exists; everything else rejects it. With `await` inside one
`try`/`catch` both arrive in the same place.

Rejections any function can produce:

- `Screen Recording permission is not granted to Sunmao`, `code`
  `"screen-recording-missing"`
- `could not start screencapture: ...`
- `the captured image could not be read`

## capture({shadow = false}) -> Promise<{action, image} | null>

The complete screenshot interface. The screen dims at once and freezes, and the
window under the pointer lights up, or the whole display where there is no
window.

- A double click chooses it and finishes with `action: "copy"`.
- A click chooses it and keeps it on screen with a toolbar: rectangle,
  arrow, pen, text and pixelate, three sizes, colors, undo, and the buttons Save and Copy.
- A drag chooses a rectangle, within one display, and opens the same toolbar.
  Dragging its edges or corners resizes it; what was drawn stays in place.
- A right click goes back to choosing, or cancels while choosing. Escape
  cancels. Cancelling resolves with `null`.

`action` is `"save"` or `"copy"`: what the user asked for. Doing it is up to
the plugin. `image` includes what was drawn.

A window is captured whole, also where other windows cover it, with
transparent corners. `shadow`: boolean, whether to add a shadow around a
captured window. Rectangles and displays never have one.

```js
const result = await sunmao.screenshot.capture();
if (result?.action === "save") await sunmao.image.save(result.image);
if (result?.action === "copy") sunmao.clipboard.writeImage(result.image);
```

Throws `options must be an object, like {shadow: true}` or
`shadow must be true or false`. Rejects like `selectRegion`.

## select({shadow = false}) -> Promise<image | null>

The same way of choosing, without the toolbar: a click or a drag finishes at
once. For plugins that do something else with the picture, such as OCR.

```js
const image = await sunmao.screenshot.select();
if (image) sunmao.clipboard.writeImage(image);
```

Prefer this over `selectRegion` and `selectWindow` unless the plugin needs
exactly one of the two. Throws and rejects like `capture`.

## selectRegion() -> Promise<image | null>

The user drags a rectangle. Resolves with `null` if they press Esc.

```js
const image = await sunmao.screenshot.selectRegion();
if (!image) return; // cancelled
```

Also rejects with `another screenshot selection is already in progress`, `code`
`"busy"`: only one selection, by any plugin, can be open at a time.

## selectWindow() -> Promise<image | null>

The user clicks a window. The image is the window without its shadow; rounded
corners are transparent. Resolves with `null` if cancelled. Rejects like
`selectRegion`.

```js
const image = await sunmao.screenshot.selectWindow();
```

## fullScreen({display}) -> Promise<image>

Captures one whole display without asking the user. Permission `"screen"`.

- `display` (number, default `0`): index of the display, `0` being the main one.

```js
const image = await sunmao.screenshot.fullScreen();
const second = await sunmao.screenshot.fullScreen({ display: 1 });
```

- Throws `display must be a whole number from 0 to N, 0 being the main display`.
- Rejects with `the screen could not be captured: ...`.

## region({x, y, width, height}) -> Promise<image>

Captures a fixed rectangle without asking the user. Permission `"screen"`. All four fields are
required, in points, with the origin at the top left of the main display and
y pointing down. Displays left of or above the main one have negative
coordinates.

```js
const image = await sunmao.screenshot.region({ x: 0, y: 0, width: 400, height: 300 });
```

- Throws `region must be an object {x, y, width, height}`,
  `region.<field> must be a number, in points`,
  `region.width and region.height must be greater than 0` or
  `region does not overlap any display`.
- Rejects with `the screen could not be captured: ...`.

## Limits

- `image.width` and `image.height` are pixels. On a Retina display they are
  twice the size in points; divide by `image.scale` to get points.
- Fractional regions grow to whole points.
- The result does not say where on the screen the user selected.
- Holding Control while selecting makes macOS put the capture on the clipboard
  instead; the promise then resolves with `null`.
- There is no shutter sound, and the pointer is not in the picture.
- Reloading the plugin cancels a selection in progress.
