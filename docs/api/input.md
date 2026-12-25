# sunmao.input

Synthesizes mouse and keyboard events, as if the user had made them.

Manifest permission: `"input"`. macOS permission: Accessibility. Without it,
every function except `position` throws
`Accessibility permission is not granted to Sunmao`,
`code` `"accessibility-missing"`.

Coordinates are global, in points: origin at the top left of the main
display, y down. Displays left of or above the main one have negative
coordinates.

Functions return as soon as the events are posted, before the target app has
handled them. To wait for an app to react, use `setTimeout`.

## click({button, count, x, y})

- `button`: `"left"` (default), `"right"` or `"middle"`.
- `count`: 1 (default), 2 for a double click, 3 for a triple click.
- `x`, `y`: where to click; both or neither. Default: at the pointer. The
  pointer moves there and stays.

```js
sunmao.input.click();
sunmao.input.click({ button: "middle", x: 400, y: 300 });
```

Throws: `button must be "left", "right" or "middle"`,
`count must be 1, 2 or 3`, `x and y must be given together`,
`x must be a finite number`, `options must be an object, ...`.

## mouseDown({button, x, y}), mouseUp({button, x, y})

Press or release a button. Arguments and errors as for `click`, without
`count`. Buttons still held when the plugin unloads are released.

```js
// Drag from (100, 100) to (300, 200)
sunmao.input.mouseDown({ x: 100, y: 100 });
sunmao.input.moveTo(200, 150);
sunmao.input.moveTo(300, 200);
sunmao.input.mouseUp({ x: 300, y: 200 });
```

## moveTo(x, y)

Moves the pointer. While a button is held through `mouseDown`, this drags.
Both arguments are required numbers; throws `x must be a number` otherwise.

```js
sunmao.input.moveTo(400, 300);
```

## scroll({dx, dy})

Scrolls whatever is under the pointer, in lines. Positive `dy` scrolls down
(towards the end of the document), positive `dx` scrolls right. Defaults are
0. Fractions are rounded away from zero.

```js
sunmao.input.scroll({ dy: 5 });
sunmao.input.scroll({ dy: -5 }); // up
```

Throws: `dy must be a finite number`,
`dy must be between -1000 and 1000 lines`.

## position() -> {x, y}

The pointer's position. Works without Accessibility.

```js
const { x, y } = sunmao.input.position();
```

## key(combo)

Presses and releases a key with modifiers. The syntax is described under
[Key combos](hotkey.md#key-combos).

```js
sunmao.input.key("cmd+c");
```

Throws: `combo must be a string`, `invalid key combo "...": ...`.

## keyDown(combo), keyUp(combo)

Press or release only. Arguments and errors as for `key`. Release with the
same combo. Keys still held when the plugin unloads are released.

```js
sunmao.input.keyDown("space");
setTimeout(() => sunmao.input.keyUp("space"), 500);
```

## type(text)

Types text into the focused control, whatever the keyboard layout. Any
Unicode works, emoji included. A line break presses Return and a tab presses
Tab, so in a chat box a line break may send the message.

```js
sunmao.input.type("Hello, 世界");
```

Throws: `text must be a string`, `text must be at most 20000 characters; ...`.

## Limits

- `key` names positions on the US layout, so `"cmd+z"` presses another letter
  on, for example, a German layout. Use `type` for text.
- Modifiers are attached to the key event; the modifier keys themselves are
  not pressed. Ordinary shortcuts work. Things that wait for the modifier to
  be released, such as the `cmd+tab` switcher, do not.
- With an input method active (Chinese, Japanese, etc.), typed Latin letters
  may end up in its composition window. For long or exact text, put it on the
  clipboard and press `"cmd+v"`.
- `keyDown` does not repeat the key.
- `click` and `mouseDown` keep the modifiers the user is physically holding.
- Password fields may ignore synthesized keys.
