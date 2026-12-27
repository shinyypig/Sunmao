// Switches the input source when another app comes to the front. Apps in the
// settings have a fixed language; for others, what was last used there is kept.

// macOS reports a switch a little later. A report after this is the user's.
const REPORT_TIME = 1000;

/** The source last used for each language, by id: some people have several. */
const lastUsed = sunmao.storage.get("lastUsed") ?? {};
/** Bundle id -> id of the source last used there. */
const remembered = sunmao.storage.get("apps") ?? {};

let front = sunmao.apps.frontmost();
/** What this plugin has just switched to: {id, until}. */
let switching = null;

const isSwitching = () => switching !== null && Date.now() < switching.until;

const languageOf = ({ language }) => (language?.startsWith("zh") ? "chinese" : language?.startsWith("en") ? "english" : null);

function wanted(app, sources) {
  for (const language of ["english", "chinese"]) {
    if (!sunmao.settings.get(language).includes(app.bundleId)) continue;
    const fitting = sources.filter((source) => languageOf(source) === language);
    return fitting.find(({ id }) => id === lastUsed[language]) ?? fitting[0];
  }
  if (!sunmao.settings.get("remember")) return undefined;
  return sources.find(({ id }) => id === remembered[app.bundleId]);
}

async function apply(app) {
  const source = wanted(app, sunmao.inputSource.list());
  if (!source || source.id === sunmao.inputSource.current()?.id) return;
  switching = { id: source.id, until: Date.now() + REPORT_TIME };
  try {
    await sunmao.inputSource.select(source.id);
  } catch (error) {
    switching = null;
    console.error(`${app.name}: ${error.message}`);
  }
}

/** The user chose a source. */
function learn(source) {
  const language = languageOf(source);
  if (language && lastUsed[language] !== source.id) {
    lastUsed[language] = source.id;
    sunmao.storage.set("lastUsed", lastUsed);
  }
  if (front?.bundleId && remembered[front.bundleId] !== source.id) {
    remembered[front.bundleId] = source.id;
    sunmao.storage.set("apps", remembered);
  }
}

sunmao.apps.onActivate((app) => {
  // Also when it never changed there: what was in use is what belongs there.
  const source = sunmao.inputSource.current();
  if (source && front && front.bundleId !== app.bundleId && !isSwitching()) learn(source);
  front = app;
  apply(app);
});

sunmao.inputSource.onChange((source) => {
  const isOwn = isSwitching() && switching?.id === source.id;
  switching = null;
  if (!isOwn) learn(source);
});

// An app can only have one fixed language: ticking it in one list takes it out
// of the other.
for (const [key, other] of [["english", "chinese"], ["chinese", "english"]]) {
  sunmao.settings.onChange(key, (apps) => {
    const rest = sunmao.settings.get(other).filter((app) => !apps.includes(app));
    if (rest.length < sunmao.settings.get(other).length) sunmao.settings.set(other, rest);
  });
}

const current = sunmao.inputSource.current();
if (current) learn(current);
