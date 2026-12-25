// Current temperature in the menu bar. The place, the unit and how often to
// refresh are settings. Data: https://open-meteo.com, no key needed.

// Editing the settings causes several changes in a row: wait for a pause.
const SETTLE_DELAY = 500;
// After a failure. Most likely the network is not there yet, so waiting for the
// whole interval would be too long.
const RETRY_DELAY = 60 * 1000;

const item = sunmao.ui.statusItem({
  title: "–°",
  symbol: "thermometer.medium",
  menu: menu(sunmao.translate("Loading…")),
});

function menu(status) {
  const place = sunmao.settings.get("place");
  return [
    { title: place ? `${place}: ${status}` : status },
    { separator: true },
    { title: sunmao.translate("Refresh Now"), onClick: refresh },
  ];
}

let timer = null;
// Counts up whenever a refresh is scheduled, so that a response that arrives
// after a newer refresh or a changed setting can be told apart and dropped.
let current = 0;

function refreshIn(milliseconds) {
  current += 1;
  clearTimeout(timer);
  timer = setTimeout(refresh, milliseconds);
}

async function refresh() {
  refreshIn(sunmao.settings.get("interval") * 60 * 1000);
  const started = current;
  let changes;
  let failed = false;
  try {
    changes = await load();
  } catch (error) {
    // Keep showing the last temperature; the menu says it is stale.
    console.warn("refresh failed:", error.message);
    failed = true;
    changes = { menu: menu(sunmao.translate("refresh failed: {reason}", { reason: error.message })) };
  }
  if (started !== current) return;
  item.update(changes);
  if (failed) refreshIn(RETRY_DELAY);
}

async function load() {
  const { latitude, longitude, unit } = sunmao.settings.all();
  const response = await sunmao.http.request(
    "https://api.open-meteo.com/v1/forecast" +
      `?latitude=${latitude}&longitude=${longitude}&current=temperature_2m&temperature_unit=${unit}`
  );
  // Errors come as {"error": true, "reason": "..."}.
  if (!response.ok) throw new Error(response.json?.reason ?? `HTTP ${response.status}`);

  const temperature = response.json?.current?.temperature_2m;
  if (typeof temperature !== "number") throw new Error("unexpected response");

  const symbol = unit === "fahrenheit" ? "°F" : "°C";
  const time = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
  return {
    title: `${Math.round(temperature)}°`,
    menu: menu(sunmao.translate("{temperature}, updated {time}", { temperature: `${temperature} ${symbol}`, time })),
  };
}

refresh();

sunmao.settings.onChange(() => {
  // The old temperature may belong to another place or unit.
  item.update({ title: "–°", menu: menu(sunmao.translate("Loading…")) });
  refreshIn(SETTLE_DELAY);
});
