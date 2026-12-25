// Keeps what was copied: texts with their formatting, images and files. A hot
// key (cmd+shift+v by default) shows it as cards along the bottom of the
// screen; the chosen one is pasted into the app in front.
//
// The contents are files in this plugin's data folder, readable only by the
// user but not encrypted. What password managers mark as secret is skipped,
// and so are the apps listed in the settings.

// Gives the app in front time to notice the new clipboard and the focus.
const PASTE_DELAY = 100;
// Enough to show and to search; the clip itself has the full text.
const TEXT_LENGTH = 2000;

// Most recent first. `id` is also the id of the clip.
let entries = sunmao.storage.get("entries") ?? importOldHistory();

// Version 1 kept plain strings.
function importOldHistory() {
  const texts = sunmao.storage.get("history") ?? [];
  sunmao.storage.remove("history");
  return texts.map((text, index) => ({ id: `old-${index}`, kind: "text", text, length: text.length, hash: text }));
}

function save(changed) {
  entries = changed;
  sunmao.storage.set("entries", entries);
  sunmao.clipboard.keepClips(entries.map((entry) => entry.id));
}

// Pinned entries do not count towards the limit.
function withinLimit(list) {
  let room = sunmao.settings.get("maxItems");
  return list.filter((entry) => entry.pinned || room-- > 0);
}

function isIgnored(app) {
  const names = sunmao.settings.get("ignoredApps").split(/[,，]/).map((name) => name.trim().toLowerCase());
  return app !== null && names.includes(app.toLowerCase());
}

function remember() {
  const clip = sunmao.clipboard.capture();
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
  };
  save(withinLimit([entry, ...entries.filter((other) => other !== same)]));
}

function use(entry, plain) {
  if (entry.id.startsWith("old-")) {
    sunmao.clipboard.writeText(entry.text);
  } else {
    sunmao.clipboard.restore(entry.id, { plain });
  }
  save([{ ...entry, date: Date.now() }, ...entries.filter((other) => other.id !== entry.id)]);

  if (!sunmao.settings.get("pasteImmediately")) {
    sunmao.ui.hud("Copied");
    return;
  }
  setTimeout(() => {
    try {
      sunmao.input.key("cmd+v");
    } catch (error) {
      // Most likely the Accessibility permission is missing.
      console.warn(`could not paste: ${error.message}`);
      sunmao.ui.hud("Copied, but could not paste");
    }
  }, PASTE_DELAY);
}

// Pressing the hot key again closes the shelf.
async function show() {
  try {
    const choice = await sunmao.ui.shelf({
      placeholder: "Search clipboard",
      items: withinLimit(entries).map((entry) => ({ ...entry, clip: entry.id })),
      onPin: (id, pinned) => save(entries.map((entry) => (entry.id === id ? { ...entry, pinned } : entry))),
      onRemove: (id) => save(entries.filter((entry) => entry.id !== id)),
      onClear: () => save(entries.filter((entry) => entry.pinned)),
    });
    const entry = choice && entries.find(({ id }) => id === choice.id);
    if (entry) use(entry, choice.plain || sunmao.settings.get("plainText"));
  } catch (error) {
    console.error(error);
    sunmao.ui.hud(error.message);
  }
}

save(entries);
sunmao.clipboard.onChange(remember);
sunmao.settings.bindHotkey("hotkey", show);
