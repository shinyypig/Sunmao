// Keeps what was copied: texts with their formatting, images and files. A hot
// key (cmd+shift+v by default) shows it as cards along the bottom of the
// screen; the chosen one is pasted into the app in front.
//
// The contents are files in this plugin's data folder, readable only by the
// user but not encrypted. What password managers mark as secret is skipped,
// and so are the apps listed in the settings.

// Gives the app in front time to notice the new clipboard and the focus.
const PASTE_DELAY = 100;
// Between two pastes, for the app to have read the first.
const NEXT_DELAY = 300;
// Enough to show and to search; the clip itself has the full text.
const TEXT_LENGTH = 2000;
const DAY = 24 * 60 * 60 * 1000;

const wait = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

// Most recent first. `id` is also the id of the clip.
let entries = (sunmao.storage.get("entries") ?? importOldHistory()).map((entry) => ({ date: Date.now(), ...entry }));
let isOpen = false;

// Version 1 kept plain strings.
function importOldHistory() {
  const texts = sunmao.storage.get("history") ?? [];
  sunmao.storage.remove("history");
  return texts.map((text, index) => ({ id: `old-${index}`, kind: "text", text, length: text.length, hash: text }));
}

function save(changed) {
  sunmao.storage.set("entries", changed);
  entries = changed;
  sunmao.clipboard.keepClips(entries.map((entry) => entry.id));
}

// What the settings allow to keep. Pinned entries always stay and do not count.
function current(list = entries) {
  const days = sunmao.settings.get("keepDays"); // 0: forever
  const oldest = days > 0 ? Date.now() - days * DAY : 0;
  let room = sunmao.settings.get("maxItems");
  return list.filter((entry) => entry.pinned || (entry.date >= oldest && room-- > 0));
}

const cards = () => current().map((entry) => ({ ...entry, clip: entry.id }));

function refreshShelf() {
  if (isOpen) sunmao.ui.updateShelf(cards());
}

// Remembering

function isIgnored(app) {
  const names = sunmao.settings.get("ignoredApps").split(/[,，]/).map((name) => name.trim().toLowerCase());
  return app !== null && names.includes(app.toLowerCase());
}

async function remember() {
  const clip = await sunmao.clipboard.capture();
  if (!clip) return;
  if (isIgnored(clip.app) || (clip.kind === "text" && clip.text.trim() === "")) {
    save(entries); // drops the clip again
    return;
  }
  const same = entries.find((entry) => entry.hash === clip.hash);
  const entry = {
    ...clip,
    text: clip.text.slice(0, TEXT_LENGTH),
    length: clip.text.length,
    date: Date.now(),
    pinned: same?.pinned ?? false,
    imageText: same?.imageText,
  };
  save(current([entry, ...entries.filter((other) => other !== same)]));
  refreshShelf();
  readImages();
}

let isReading = false;

// Recognizes the text in images that have not been looked at yet, one by one.
async function readImages() {
  if (isReading) return;
  isReading = true;
  const failed = new Set();
  const next = () =>
    sunmao.settings.get("readImages") &&
    entries.find(({ id, kind, imageText }) => kind === "image" && imageText === undefined && !failed.has(id));
  for (let entry = next(); entry; entry = next()) {
    const { id } = entry;
    try {
      const image = sunmao.clipboard.clipImage(id);
      const { text } = await sunmao.ocr.recognize(image);
      sunmao.image.release(image);
      save(entries.map((other) => (other.id === id ? { ...other, imageText: text } : other)));
      refreshShelf();
    } catch (error) {
      failed.add(id);
      console.warn(`could not read the text in an image: ${error.message}`);
    }
  }
  isReading = false;
}

// Pasting

// Puts entries on the clipboard; more than one only if they go together.
function copy(list, plain) {
  const [entry] = list;
  if (list.length > 1) {
    sunmao.clipboard.restore(list.map(({ id }) => id));
  } else if (entry.kind === "image" && plain && entry.imageText) {
    sunmao.clipboard.writeText(entry.imageText);
  } else if (entry.id.startsWith("old-")) {
    sunmao.clipboard.writeText(entry.text);
  } else {
    sunmao.clipboard.restore(entry.id, {
      // Files have no formatting; plain would paste their paths.
      plain: plain || (entry.kind === "text" && sunmao.settings.get("plainText")),
    });
  }
}

async function use({ ids, plain }) {
  const chosen = ids.map((id) => entries.find((entry) => entry.id === id)).filter(Boolean);
  if (chosen.length === 0) return;

  // Texts are joined and files become one selection. Anything else is pasted
  // one after the other.
  const goTogether =
    chosen[0].kind !== "image" && chosen.every(({ id, kind }) => kind === chosen[0].kind && !id.startsWith("old-"));
  const steps = goTogether ? [chosen] : chosen.map((entry) => [entry]);

  if (!sunmao.settings.get("pasteImmediately")) {
    if (steps.length > 1) {
      sunmao.ui.hud(sunmao.translate("Only texts, or only files, can be copied together"));
    } else {
      copy(steps[0], plain);
      sunmao.ui.hud(sunmao.translate("Copied"));
    }
    return;
  }
  for (const [index, step] of steps.entries()) {
    if (index > 0) await wait(NEXT_DELAY);
    copy(step, plain);
    await wait(PASTE_DELAY);
    sunmao.input.key("cmd+v");
  }

  // Not while the shelf stays open: cards must not move under the pointer.
  if (!isOpen && chosen.length === 1) {
    const [entry] = chosen;
    save([{ ...entry, date: Date.now() }, ...entries.filter(({ id }) => id !== entry.id)]);
  }
}

// One at a time, so that quick clicks paste in order.
let pasting = Promise.resolve();

function paste(choice) {
  pasting = pasting
    .then(() => use(choice))
    .catch((error) => {
      console.error(error);
      sunmao.ui.hud(error.userMessage ?? error.message);
    });
}

// Pressing the hot key again closes the shelf.
async function show() {
  const shelf = sunmao.ui.shelf({
    placeholder: sunmao.translate("Search clipboard"),
    items: cards(),
    onChoose: paste, // while the shelf is kept open
    onPin: (id, pinned) => save(entries.map((entry) => (entry.id === id ? { ...entry, pinned } : entry))),
    onRemove: (id) => save(entries.filter((entry) => entry.id !== id)),
    onClear: () => save(entries.filter((entry) => entry.pinned)),
  });
  isOpen = true;
  const choice = await shelf;
  isOpen = false;
  if (choice) paste(choice);
}

const tidy = () => save(current());
tidy();
setInterval(tidy, 60 * 60 * 1000);
// One after the other, so that two quick copies stay in order.
let remembering = Promise.resolve();
sunmao.clipboard.onChange(() => {
  remembering = remembering.then(remember).catch((error) => console.error(error));
});
sunmao.settings.onChange("readImages", readImages);
sunmao.settings.bindHotkey("hotkey", show);
readImages();
