// Keeps the last texts that were copied. Cmd+Shift+V lists them; the chosen
// one goes to the clipboard and is pasted into the app in front.
//
// The history is stored unencrypted in this plugin's storage, and it includes
// everything that is copied as text, passwords too. "Clear History" at the
// end of the list empties it.

const LIMIT = 50;
const MAX_LENGTH = 10000;
// Gives the app in front time to notice the new clipboard and the focus.
const PASTE_DELAY = 100;

let history = sunmao.storage.get("history") ?? [];

function save(entries) {
  history = entries;
  sunmao.storage.set("history", history);
}

function remember(text) {
  if (!text || text.length > MAX_LENGTH || text.trim() === "") return;
  if (history[0] === text) return;
  save([text, ...history.filter((entry) => entry !== text)].slice(0, LIMIT));
}

function describe(text) {
  const lines = text.split(/\r?\n/).map((line) => line.trim()).filter((line) => line !== "");
  const count = text.length === 1 ? "1 character" : `${text.length} characters`;
  return {
    title: lines[0],
    subtitle: lines.length > 1 ? `${count} · ${lines[1]}` : count,
    value: { text },
  };
}

function paste(text) {
  sunmao.clipboard.writeText(text);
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

let picking = false;

async function showHistory() {
  if (picking) return;
  if (history.length === 0) {
    sunmao.ui.hud("Clipboard history is empty");
    return;
  }
  picking = true;
  try {
    const choice = await sunmao.ui.pick({
      placeholder: "Clipboard history",
      items: [...history.map(describe), { title: "Clear History", value: { clear: true } }],
    });
    if (choice === null) return;
    if (choice.value.clear) {
      save([]);
      sunmao.ui.hud("Clipboard history cleared");
    } else {
      paste(choice.value.text);
    }
  } catch (error) {
    console.error(error);
  } finally {
    picking = false;
  }
}

sunmao.clipboard.onChange(({ types }) => {
  if (types.includes("text")) remember(sunmao.clipboard.readText());
});

sunmao.hotkey.register("cmd+shift+v", showHistory);
