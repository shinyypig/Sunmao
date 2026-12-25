# sunmao.storage

A small persistent key-value store for the plugin's own data. It survives
reloads and restarts, and no other plugin can see it.

Always available, no manifest permission needed.

For choices the user makes, use [sunmao.settings](settings.md): the host then
draws the controls. Storage is for what the plugin itself has to remember.

All functions return their result directly, not a Promise.

## get(key) -> value | undefined

A copy of the stored value, or `undefined` if there is none.

```js
const count = sunmao.storage.get("count") ?? 0;
```

Changing an object that came from `get` does not change what is stored; call
`set` again.

## set(key, value)

Stores a value, replacing the old one, and writes it to disk before it
returns. The value must be JSON-serializable: a string, number, boolean,
array or plain object. It is stored as `JSON.stringify` sees it: a `Date`
becomes a string, and fields that hold functions are left out.

```js
sunmao.storage.set("count", count + 1);
sunmao.storage.set("recent", ["one", "two"]);
```

Throws:

- `value must not be undefined or null; use remove(key) to delete`
- `value is not JSON-serializable`
- `could not save storage: ...`

## remove(key)

Deletes a value. Does nothing if there is none. Throws
`could not save storage: ...`.

```js
sunmao.storage.remove("recent");
```

## keys() -> [string]

All keys in use, sorted.

```js
for (const key of sunmao.storage.keys()) console.log(key);
```

`get`, `set` and `remove` throw `key must be a string`.

## Limits

- Everything is one JSON file,
  `~/Library/Application Support/Sunmao/Data/<id>/storage.json`, which is
  read once when the plugin loads and rewritten as a whole on every change.
  Keep it small, a few megabytes at most, and do not call `set` many times a
  second.
- The file is not encrypted. Do not store passwords in it.
- Image handles cannot be stored usefully; see [sunmao.image](image.md).
