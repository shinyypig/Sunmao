# sunmao.clipboard

Reads, writes and watches the system clipboard.

- Manifest: `"permissions": ["clipboard"]`
- System permission: none, but macOS may ask the user before letting Sunmao
  read what another app copied. The read waits for the answer.

These functions return their result directly, not a Promise.

## readText() -> string | null

The clipboard's text, or `null` if it holds none.

```js
const text = sunmao.clipboard.readText();
if (text !== null) console.log(text.length);
```

Throws `reading the clipboard is turned off for Sunmao in System Settings`.

## writeText(text)

Replaces the clipboard's contents with a string.

```js
sunmao.clipboard.writeText("hello");
```

Throws `text must be a string` (convert numbers with `String(n)`) or
`could not write to the clipboard`.

## readImage() -> image | null

The clipboard's image as a handle (see [image.md](image.md)), or `null` if it
holds none. An image file copied in Finder is a file, not an image: `null`.

```js
const image = sunmao.clipboard.readImage();
```

Throws like `readText`.

## writeImage(image)

Replaces the clipboard's contents with an image.

```js
sunmao.clipboard.writeImage(image);
```

Throws `image must be an image handle`,
`image refers to an image that was released or is no longer kept`,
`could not encode the image` or `could not write to the clipboard`.

## onChange(callback) -> unsubscribe

Calls `callback({types})` after the clipboard's contents change. `types` is an
array with any of `"text"`, `"image"` and `"files"`; it is empty if the
contents are something else. Call the returned function to stop.

```js
const unsubscribe = sunmao.clipboard.onChange(({ types }) => {
  if (types.includes("text")) console.log(sunmao.clipboard.readText());
});
```

Throws `callback must be a function`.

Not reported:

- What the clipboard holds at the time of subscribing.
- Changes this plugin makes itself with `writeText` or `writeImage`. Changes
  made by other plugins are reported.
- Contents that password managers and similar apps mark as concealed or
  transient (`org.nspasteboard.ConcealedType`,
  `org.nspasteboard.TransientType`).
- The clipboard being emptied.

## Limits

- The clipboard is checked about twice a second. Of several changes in between
  only the last is reported, and the contents can change again before the
  callback reads them.
- `readText` and `readImage` do not filter: called on their own they also
  return concealed contents. To respect password managers, read only inside an
  `onChange` callback, never on a timer.
- Files are reported by `onChange`, but there is no function to read their
  paths. For files copied in Finder `readText` usually gives their names.
- Only plain text is supported; formatting is lost.
