# sunmao.selection

The text selected in the app in front.

- Manifest: `"permissions": ["selection"]`
- System permission: Accessibility, granted to Sunmao by the user

## text({copy = true}) -> Promise<string | null>

Asks the app for its selection. Many apps answer, but browsers and Electron apps
often do not. Then, unless `copy` is `false`, Sunmao presses Command-C, reads the
text and puts the clipboard back as it was. No plugin is told about that copy.

Resolves with `null` if nothing is selected, or if it cannot be found out.

```js
sunmao.settings.bindHotkey("hotkey", async () => {
  const text = await sunmao.selection.text();
  if (text) sunmao.ui.hud(`${text.length} characters`);
});
```

Rejects with `Accessibility permission is not granted to Sunmao`,
`code` `"accessibility-missing"`.

## Limits

- With `copy`, some editors copy the whole line when nothing is selected, and
  some apps beep.
- If the clipboard holds more than 20 MB, Sunmao does not press Command-C, since
  it could not put that back.
- Password fields do not give out their text.
