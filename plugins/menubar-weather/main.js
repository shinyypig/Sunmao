// Current temperature in the menu bar, refreshed every 15 minutes.
// Data: https://open-meteo.com, no key needed.

// Change these to your own place.
const place = { name: "Berlin", latitude: 52.52, longitude: 13.41 };

const url =
  "https://api.open-meteo.com/v1/forecast" +
  `?latitude=${place.latitude}&longitude=${place.longitude}&current=temperature_2m`;

const item = sunmao.ui.statusItem({
  title: "–°",
  symbol: "thermometer.medium",
  menu: menu("Loading…"),
});

function menu(status) {
  return [
    { title: `${place.name}: ${status}` },
    { separator: true },
    { title: "Refresh Now", onClick: refresh },
  ];
}

async function refresh() {
  try {
    const response = await sunmao.http.fetch(url);
    // Errors come as {"error": true, "reason": "..."}.
    if (!response.ok) throw new Error(response.json?.reason ?? `HTTP ${response.status}`);

    const temperature = response.json?.current?.temperature_2m;
    if (typeof temperature !== "number") throw new Error("unexpected response");

    const unit = response.json.current_units?.temperature_2m ?? "°C";
    const time = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
    item.update({
      title: `${Math.round(temperature)}°`,
      menu: menu(`${temperature} ${unit}, updated ${time}`),
    });
  } catch (error) {
    // Keep showing the last temperature; the menu says it is stale.
    console.warn("refresh failed:", error.message);
    item.update({ menu: menu(`refresh failed: ${error.message}`) });
  }
}

refresh();
setInterval(refresh, 15 * 60 * 1000);
