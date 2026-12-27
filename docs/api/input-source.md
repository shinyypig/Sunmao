# sunmao.inputSource

The keyboard layout or input method the user types with, and switching it.

Manifest permission: `"inputSource"`. No macOS permission needed.

A source is `{id, name, language}`. `id` identifies it for good, such as
`"com.apple.keylayout.ABC"`; `name` is what the input menu shows; `language` is
the main language it is for, such as `"en"` or `"zh-Hans"`, or `null`.

## current() -> source | null

The source in use.

## list() -> [source]

The sources the user has turned on in System Settings, in no particular order.

## select(id) -> Promise<source>

Switches to a source, for all apps, as the input menu does.

```js
const chinese = sunmao.inputSource.list().find(({ language }) => language?.startsWith("zh"));
if (chinese) await sunmao.inputSource.select(chinese.id);
```

Rejects with `no input source "..." is turned on` or
`macOS refused to switch the input source (error n)`.

## onChange(callback) -> unsubscribe

Calls `callback(source)` after the source changed, whoever changed it: the user,
macOS, or a plugin, also this one.

## Limits

- An input method can have an English mode of its own, often on Shift. It is
  neither seen nor changed.
- An input method that was not used since login may miss the first letters
  while it starts.
- In password fields macOS itself allows only plain keyboard layouts.
