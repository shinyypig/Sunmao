# sunmao.image

Saves and releases images. Always available, no manifest permission needed.

An image is a handle, a plain object without pixel data:

```js
{ type: "image", id: "image-3", width: 800, height: 600, scale: 2 }
```

`width` and `height` are in pixels, `scale` is pixels per point. Handles come
from `sunmao.screenshot` and `sunmao.clipboard.readImage()` and are passed to
`sunmao.ocr`, `sunmao.clipboard.writeImage()` and `sunmao.ui.pin()`.

## save(image, {directory, name, format}) -> Promise<string>

Writes the image to a file and resolves with its full path. All options are
optional:

- `directory`: `"desktop"` (default), `"downloads"` or `"pictures"`. Nothing
  else is possible, not even subfolders.
- `name`: file name without extension. Default `Sunmao <date> <time>`.
- `format`: `"png"` (default) or `"jpeg"` (extension `.jpg`, transparent parts
  become white).

An existing file is never overwritten: `Shot.png` becomes `Shot 2.png`, then
`Shot 3.png`. Use the resolved path to know which.

```js
const path = await sunmao.image.save(image, { directory: "pictures", name: "Shot" });
console.log("saved to", path);
```

Throws immediately:

- `image must be an image handle`
- `image refers to an image that was released or is no longer kept`
- `options must be an object, ...`
- `directory must be "desktop", "downloads" or "pictures"`
- `format must be "png" or "jpeg"`
- `name must be a string`, `name must not be empty`,
  `name must be at most 240 bytes long`
- `name must be a plain file name without "/", "\", ":" or ".."`. Write times
  as `14.30`, not `14:30`.
- `name must not start with "." or contain control characters`

Rejects:

- `could not encode the image as ...`
- `could not save to the <directory> folder: ...`, for example when the user
  does not let Sunmao use that folder. macOS may ask them on the first save,
  and the promise waits for the answer.

## release(image)

Frees the image's memory. The handle is unusable afterwards. Releasing twice
is harmless.

```js
sunmao.image.release(image);
```

Throws `image must be an image handle`.

## Limits

- A plugin keeps at most 32 images, and about 300 MB of them. Beyond that the oldest is dropped, as if
  released. Release images when done with them.
- Handles are valid only in the plugin that got them and only until it
  reloads. Storing one in `sunmao.storage` is useless; save the image instead.
- There is no way to load an image from a file.
