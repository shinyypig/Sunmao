# sunmao.clipboard

Reads, writes and watches the system clipboard.

- Manifest: `"permissions": ["clipboard"]`. A plugin that only puts something on
  the clipboard asks for `"clipboardWrite"` instead, which gives `writeText`
  and `writeImage` and does not let it see what the user copies.
- System permission: none, but macOS may ask the user before letting Sunmao
  read what another app copied. The promise waits for the answer.

`readText`, `readImage` and `capture` return a Promise. The others return
their result directly.

## readText() -> Promise<string | null>

The clipboard's text, or `null` if it holds none.

```js
const text = await sunmao.clipboard.readText();
if (text !== null) console.log(text.length);
```

Rejects with `reading the clipboard is turned off for Sunmao in System Settings`,
`code` `"clipboard-denied"`.

## writeText(text)

Replaces the clipboard's contents with a string.

```js
sunmao.clipboard.writeText("hello");
```

Throws `text must be a string` (convert numbers with `String(n)`) or
`could not write to the clipboard`.

## readImage() -> Promise<image | null>

The clipboard's image as a handle (see [image.md](image.md)), or `null` if it
holds none. An image file copied in Finder is a file, not an image: `null`.

```js
const image = await sunmao.clipboard.readImage();
```

Rejects like `readText`.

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
const unsubscribe = sunmao.clipboard.onChange(async ({ types }) => {
  if (types.includes("text")) console.log(await sunmao.clipboard.readText());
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

## capture() -> Promise<clip | null>

Keeps the current contents, with their formatting, as a file in the plugin's
data folder, and describes them:

- `id`: string, for `restore` and `keepClips`, and `clip` in
  [`sunmao.ui.shelf`](ui.md)
- `kind`: `"text"`, `"image"` or `"files"`
- `text`: the full text; for files their names; `""` for images
- `files`: array of paths, only for files
- `width`, `height`: in pixels, only for images
- `bytes`: size of the clip
- `hash`: equal for equal contents, whatever the formatting
- `app`, `bundleId`: the app in front, usually the one copied from; can be `null`

`null` if the clipboard is empty, holds something else, is marked as secret by a
password manager, or is larger than 20 MB.

```js
sunmao.clipboard.onChange(async () => {
  const clip = await sunmao.clipboard.capture();
  if (clip) console.log(clip.kind, clip.app);
});
```

Two captures can finish in a different order than they began. Wait for one
before starting the next where the order matters.

## restore(clipId, {plain = false})

Puts a clip back on the clipboard. Instead of one id, an array of them puts
several clips on it together: texts joined by line breaks, without formatting,
or files as one selection. `plain` drops the formatting of a text, and
turns files into their paths. Not reported to the plugin's own `onChange`.

Throws `there is no clip with this id` (`code` `"clip-missing"`) and `only texts, or only files, can be
put on the clipboard together`.

## clipImage(clipId) -> image

An [image handle](image.md) for an image clip, for example for
[`sunmao.ocr`](ocr.md). Release it when done.

Throws `there is no image clip with this id`.

## keepClips(clipIds)

Deletes all of the plugin's clips except these. Clips are never deleted
otherwise, so call it whenever one is no longer needed, and once at the start.
A clip whose `capture` has not finished yet is kept too.

## Limits

- The clipboard is checked about twice a second. Of several changes in between
  only the last is reported, and the contents can change again before the
  callback reads them.
- `readText` and `readImage` do not filter: called on their own they also
  return concealed contents. To respect password managers, read only inside an
  `onChange` callback, never on a timer.
- Paths of copied files are only in the result of `capture`. `readText` usually
  gives their names.
- `readText` and `writeText` are for plain text. Only `capture` and `restore` keep
  the formatting.
