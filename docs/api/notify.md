# sunmao.notify

System notifications.

Manifest: `"permissions": ["notify"]`

## show({title, body, sound}) -> Promise<void>

| Option | Default | |
| --- | --- | --- |
| `title` | the plugin's name | string |
| `body` | none | string |
| `sound` | `false` | `true` plays the default sound |

At least one of `title` and `body` must be a non-empty string. The plugin's
name is shown as the subtitle, so do not repeat it in `title`.

```js
sunmao.notify
  .show({ title: "Build finished", body: "42 tests passed", sound: true })
  .catch((error) => console.warn(error.message));
```

The first call from any plugin makes macOS ask the user whether Sunmao may
send notifications; the promise settles after they answer.

It resolves once macOS has accepted the notification. That does not mean the
user saw it: a Focus mode or the notification settings may hide it.

### Errors

The promise rejects, and `show` never throws synchronously, with:

- `notifications are turned off for Sunmao: allow them in System Settings >
  Notifications > Sunmao`: the user declined. Calling again does not ask
  again.
- `show expects an object: {title, body, sound}`, `title must be a string`,
  `body must be a string`, `title or body must be a non-empty string`
- `could not show the notification: ...` or `could not ask to send
  notifications: ...`: macOS refused, with its reason
- `notifications need Sunmao to run from its app bundle`: a development
  build started without `Scripts/build-app.sh`

## Limits

- No click handler, buttons, images or scheduling. To notify later, call
  `show` from `setTimeout`.
- A notification that has been shown cannot be updated or withdrawn.
