const args = process.argv.slice(2);
const option = (name, fallback) => {
  const index = args.indexOf(name);
  return index < 0 ? fallback : args[index + 1];
};
const category = option("--category");
const version = option("--version");
const channel = option("--channel");
const url = option("--updates-url", "https://sayall.app/updates.json");
if (!/^[a-z0-9-]+$/.test(category ?? "") || !/^\d+\.\d+\.\d+$/.test(version ?? "") || !["preview", "release"].includes(channel)) {
  console.error("usage: require-public-update.mjs --category mac --version X.Y.Z --channel preview|release");
  process.exit(2);
}
if (!/^https:\/\//.test(url)) throw new Error("updates URL must use HTTPS");
const response = await fetch(url, { headers: { accept: "application/json" }, signal: AbortSignal.timeout(20_000) });
if (!response.ok) throw new Error(`Cannot read public updates (${response.status})`);
const data = await response.json();
const entry = (data.entries ?? []).find((item) => (
  Array.isArray(item.categories)
  && item.categories.includes(category)
  && item.version === version
  && item.channel === channel
));
if (!entry) {
  console.error(JSON.stringify({ found: false, category, version, channel }));
  process.exit(1);
}
console.log(JSON.stringify({ found: true, id: entry.id, category, version, channel }));
