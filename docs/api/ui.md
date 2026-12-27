# sunmao.ui

Everything a plugin can put on screen. Plugins cannot create windows of
their own.

Manifest: `"permissions": ["ui"]`. No system permission is needed.

Everything a plugin opened is closed when it is unloaded or reloaded; a
pending `pick` promise then never settles. Invalid arguments throw
immediately, also in `pick`.

## hud(text, options?)

Shows a short text near the bottom of the screen the pointer is on, then
fades out. It never takes the focus and ignores the mouse.

- `text`: string, not empty. At most 4 lines are shown; the rest is cut off.
- `options.duration`: seconds, more than 0, at most 60. Default 1.5.
- `options.symbol`: SF Symbol name, shown above the text. An unknown one is
  left out.

Returns nothing. There is one overlay for all plugins: a new text replaces
the current one at once.

```js
sunmao.ui.hud("Copied");
sunmao.ui.hud("Saved to Desktop", { duration: 3 });
```

Throws: `text must be a string`, `text must not be empty`,
`duration must be a number`, `duration must be in seconds, ...`.

## card(options)

Slides a small card in at the top right of the screen the pointer is on, for
news about a device or something else with a state. It never takes the focus,
ignores the mouse and is not kept in Notification Center.

- `options.title`: string, required.
- `options.subtitle`: string, shown smaller below the title.
- `options.symbol`: SF Symbol name, shown on the left. An unknown one is left
  out.
- `options.level`: number from 0 to 100, shown as a ring on the right. It is
  green, and red up to 20.
- `options.duration`: seconds, more than 0, at most 60. Default 4.

Returns nothing. There is one card for all plugins: a new one replaces the
current one at once.

```js
sunmao.ui.card({ title: "Headphones", subtitle: "Connected", symbol: "headphones", level: 80 });
```

Throws: `title must be a string, and not empty`, `level must be from 0 to 100`,
`duration must be in seconds, ...`.

## pick(options) -> Promise<item | null>

Opens a searchable list, takes the keyboard, and waits for a choice.

- `options.items`: array of `{title, subtitle, value}`, at most 2000.
  - `title`: string, required.
  - `subtitle`: string, optional, shown smaller below the title.
  - `value`: anything that is plain data (string, number, boolean, null,
    array, object). Optional. Not shown and not searched.
- `options.placeholder`: string shown in the empty search field.
  Default "Search".

Resolves with a copy of the chosen item, `{title, subtitle, value}`, without
the fields it did not have. Resolves with `null` when the user pressed
Escape or clicked elsewhere. Always handle `null`.

```js
const choice = await sunmao.ui.pick({
  placeholder: "Open project",
  items: [
    { title: "Sunmao", subtitle: "~/Git/Sunmao", value: { id: 1 } },
    { title: "Website", subtitle: "~/Git/website", value: { id: 2 } },
  ],
});
if (choice !== null) console.log(choice.value.id);
```

Top-level `await` is not available in `main.js`: use `pick` in an `async`
function, or with `.then()`.

Keys: type to filter, Up/Down/Page Up/Page Down move, Return chooses, Escape
cancels. A click on a row chooses it.

Search ignores case and accents and looks at title and subtitle. Every word
of the query must match, as a part of the text or as initials and the like
("vsc" finds "Visual Studio Code"). Better matches come first; equally good
ones keep the order of `items`, as does an empty query.

The app the user was in stays the frontmost app and has the keyboard again
when the promise resolves. To paste a choice into it, write the clipboard and
wait a little (needs the permissions `clipboard` and `input`):

```js
sunmao.clipboard.writeText(choice.value);
setTimeout(() => sunmao.input.key("cmd+v"), 100);
```

Throws: `items must be an array of {title, subtitle, value}`,
`items[3].title must be a string`,
`items has 2500 entries; the limit is 2000`.

Rejects: `a picker is already open; only one can be open at a time`. The
limit is across all plugins.

Limits: line breaks in titles and subtitles are shown as spaces, and only
their first 500 characters are shown and searched. The resolved item has the
full text. Functions and class instances in `value` do not survive; pass an
id and look the object up.

## shelf({items, placeholder, onChoose, onPin, onRemove, onClear}) -> Promise<{ids, plain} | null>

Cards along the bottom of the screen, with search and filters by kind. Made for
clipboard contents. Resolves with the ids of the chosen cards, more than one if
the user marked several, in the order they were marked, and whether they were
chosen with Shift (`plain`); or with `null` when closed. Calling it while the
shelf is open closes it, so a hot key can toggle it.

Each item:

- `id`: string, required, unique
- `kind`: `"text"`, `"image"` or `"files"`, required
- `text`: shown and searched; `length`: characters of the full text, if longer
- `imageText`: text in an image; searched, not shown
- `files`: array of paths
- `clip`: id of a clip from [`sunmao.clipboard.capture`](clipboard.md), for the
  picture of an image and for the preview; `width`, `height`: its size in pixels
- `app`, `bundleId`: where it came from
- `date`: milliseconds, as from `Date.now()`
- `pinned`: boolean

`onChoose({ids, plain})` adds a "Keep Open" button. While that is on, choices go
to `onChoose` and the shelf stays; the promise resolves with `null` once it is
closed. The keyboard is with the user's app then, so pasting works.

The shelf changes what it shows itself; the other callbacks are for storing it:
`onPin(id, pinned)`, `onRemove(id)`, and `onClear()` for everything not pinned.

```js
const choice = await sunmao.ui.shelf({
  items: [{ id: "1", kind: "text", text: "Hello", date: Date.now() }],
  onRemove: (id) => console.log("removed", id),
});
if (choice) console.log(choice.ids, choice.plain);
```

A click or Return chooses, Command-click marks several, Command and a digit
chooses one of the first nine, the left and right arrows move, Space shows a
preview, typing searches, Escape goes back a step or closes.

## updateShelf(items)

Shows other items in the plugin's open shelf, keeping search and selection. Does
nothing if it is not open.

## pickColor() -> Promise<{hex, red, green, blue} | null>

Shows the system's magnifier, and resolves with the color the user clicks: `hex`
such as `"#1a2b3c"`, and the parts from 0 to 255, in sRGB. `null` when cancelled
with Escape. The magnifier belongs to macOS and stays even if the plugin unloads.

```js
const color = await sunmao.ui.pickColor();
if (color) console.log(color.hex);
```

## pin(image, options?) -> {close()}

Shows an image in a borderless window that floats above other windows on all
Spaces, at its natural size (pixels divided by the image's `scale`).

- `image`: an image handle, for example from `sunmao.screenshot`.
- `options.x`, `options.y`: where the top left corner goes, in global display
  points (origin at the top left of the main display, y down). Give both or
  neither. Without them the corner goes to the pointer, moved as needed to
  keep the image on the screen. Given coordinates are used as they are.

The user can drag the image, and close it with a double-click, or by clicking
it and pressing Escape. The returned object's `close()` closes it too;
calling it again does nothing. The image may be released while pinned.

```js
const image = await sunmao.screenshot.selectRegion();
if (image !== null) {
  const pin = sunmao.ui.pin(image);
  setTimeout(() => pin.close(), 60000);
}
```

Throws: `image must be an image handle`,
`image refers to an image that was released or is no longer kept`,
`x and y must be given together, or both left out to pin at the pointer`,
`50 images are pinned already; close some first`.

The plugin is not told when the user closes a pin.

## statusItem(options) -> {update(changes), remove()}

Adds an item to the menu bar.

- `options.title`: string shown in the menu bar.
- `options.symbol`: SF Symbol name, such as `"bolt.fill"`.
  At least one of `title` and `symbol` is required.
- `options.menu`: array of menu entries, at most 2000. Clicking the item
  opens it.
- `options.onClick`: function called without arguments when the item is
  clicked. Only used while there is no menu.

A menu entry is `{title, onClick, checked}` or `{separator: true}`:

- `title`: string, required.
- `onClick`: function called without arguments. An entry without it is
  greyed out.
- `checked`: boolean, shows a check mark. It does not change by itself; pass
  a new menu to `update`.

Three other kinds of entries:

- `{title, detail, detailSymbol}` is a heading, with the text `detail` and the
  SF Symbol `detailSymbol` on the right. It cannot be clicked.
- `{choices: [{title, symbol, checked, onClick}]}` picks one of 1 to 6 values,
  as segments with the symbols and the titles below them. Both are required;
  keep the titles to a word, since long ones are cut off. A click checks a
  segment and unchecks the others, and the menu stays open.
- `{title, tiles, switches}` is a line that unfolds in the menu, for a
  setting with many values. On the right it shows the title of the checked
  tile. The menu stays open for all clicks, and the line is folded again when it
  closes.
  - `tiles`: array of 1 to 12 `{title, checked, curve, onClick}`, in rows of
    three. A click checks a tile and unchecks the others. `curve`, optional, is
    an array of numbers from -1 to 1; all tiles are drawn to the same scale.
  - `switches`: array of up to 4 `{title, checked, onClick}`, below the tiles.

```js
let on = true;
const menu = () => [
  { title: "Enabled", checked: on, onClick: toggle },
  { separator: true },
  { title: "Say hello", onClick: () => sunmao.ui.hud("Hello") },
];
function toggle() {
  on = !on;
  item.update({ symbol: on ? "bolt.fill" : "bolt", menu: menu() });
}
const item = sunmao.ui.statusItem({ symbol: "bolt.fill", menu: menu() });
```

`update({title, symbol, menu})` changes the fields that are given. A field
left out stays; `null` removes it. `menu` is replaced as a whole. A menu that
is open while it is updated changes at once if the new one has the same kinds of
entries in the same order, and otherwise the next time it is opened. `onClick`
cannot be changed.

`remove()` removes the item. Calling it again does nothing.

```js
item.update({ title: "42%", symbol: null });
item.remove();
```

Throws: `a status item needs a title or a symbol, otherwise it would be
invisible`, `menu[0].title must be a string (or use {separator: true})`,
`menu[0].onClick must be a function`, `menu[0].checked must be true or false`,
`a plugin can have at most 10 status items; remove one first`, and from
`update`: `the status item was removed`.

An unknown symbol name does not throw: a question mark is shown instead and a
warning is written to the plugin's log. There are no submenus.
