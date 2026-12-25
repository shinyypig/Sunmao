// Smallest possible plugin. It uses only what every plugin gets without
// asking: console, timers and sunmao.storage.

const loads = (sunmao.storage.get("loads") ?? 0) + 1;
sunmao.storage.set("loads", loads);

console.log(`hello from ${sunmao.plugin.name} ${sunmao.plugin.version}, load #${loads}`);

setTimeout(() => console.log("one second later"), 1000);
