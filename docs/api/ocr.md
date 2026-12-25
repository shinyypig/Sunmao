# sunmao.ocr

Recognizes text in images. Runs on the Mac, nothing is sent anywhere.

- Manifest: `"permissions": ["ocr"]`
- System permission: none (capturing the screen needs its own, see
  [screenshot.md](screenshot.md))

## recognize(image, {languages}) -> Promise<{text, lines}>

- `image`: an image handle, see [image.md](image.md).
- `languages` (array of strings, optional): BCP 47 tags, most important first.
  Default `["zh-Hans", "zh-Hant", "en-US"]`, which reads Chinese, English and
  a mix of both.

Resolves with:

- `text` (string): all lines joined with `\n`; `""` if there is no text.
- `lines` (array): `{text, x, y, width, height}` for each line, in reading
  order as far as it can be told. The frame is in pixels of the image, origin
  at the top left. Divide by `image.scale` to get points.

```js
const { text, lines } = await sunmao.ocr.recognize(image);
if (text === "") sunmao.ui.hud("No text found");
```

```js
const result = await sunmao.ocr.recognize(image, { languages: ["ja", "en"] });
```

Throws immediately:

- `image must be an image handle`
- `image refers to an image that was released or is no longer kept`
- `options must be an object, ...`
- `languages must be a non-empty array of language tags, ...`

Rejects:

- `languages: "xx" is not supported; use any of ...`, listing the tags this
  version of macOS supports
- `text recognition failed: ...`

## Limits

- For a mix of Chinese and English put the Chinese tag first. With English
  first, or alone, Chinese text comes out as garbage.
- Short tags work: `"en"` means `en-US`, `"zh-CN"` means `zh-Hans`, `"zh-TW"`
  means `zh-Hant`.
- Usually takes well under a second for a small region, but the very first use
  on a Mac can take half a minute or more while macOS prepares the model.
- The image may be released as soon as `recognize` has returned its promise.
