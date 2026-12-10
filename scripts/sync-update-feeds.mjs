import { execFileSync } from "node:child_process";
import { pathToFileURL } from "node:url";

const repository = "GetSayAll/sayall-private-platform";
const workflow = "sync-mac-update-feeds.yml";
function github(args) {
  try {
    return execFileSync("gh", args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"], timeout: 30_000 }).trim();
  } catch {
    // Do not copy private workflow logs, response bodies, or credentials to the public release log.
    throw new Error(`Feed synchronization GitHub command failed (${args[0]})`);
  }
}

export async function syncUpdateFeeds({ tag, mode = "sync", gh = github,
  now = () => performance.now(), pause = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds)),
  timeoutMilliseconds = 12 * 60_000, attempts = mode === "sync" ? 3 : 2,
  retryDelayMilliseconds = 30_000 }) {
  if (!/^v\d+\.\d+\.\d+$/.test(tag ?? "") || !["preflight", "sync"].includes(mode)) {
    throw new Error("A valid public release tag and synchronization mode are required");
  }
  if (!Number.isInteger(attempts) || attempts < 1) throw new Error("Feed synchronization attempts must be positive");
  if (!Number.isInteger(retryDelayMilliseconds) || retryDelayMilliseconds < 0) {
    throw new Error("Feed synchronization retry delay must be non-negative");
  }
  gh(["auth", "status", "--hostname", "github.com"]);
  if (gh(["api", "user", "--jq", ".login"]) !== "HD838A") throw new Error("Feed synchronization requires HD838A authorization");
  const list = ["run", "list", "--repo", repository, "--workflow", workflow, "--branch", "main",
    "--event", "workflow_dispatch", "--limit", "20", "--json", "databaseId,displayTitle,status,conclusion"];
  const title = `sync-mac-update-feeds ${mode} ${tag}`;
  const deadline = now() + timeoutMilliseconds;
  let lastError = null;

  for (let attempt = 1; attempt <= attempts; attempt += 1) {
    if (now() >= deadline) break;
    const previous = JSON.parse(gh(list));
    const lastID = Math.max(0, ...previous.map(run => run.databaseId));
    try {
      gh(["workflow", "run", workflow, "--repo", repository, "--ref", "main",
        "--raw-field", `expected_tag=${tag}`, "--raw-field", `mode=${mode}`]);
    } catch (error) {
      lastError = error;
      if (attempt < attempts) await pause(Math.min(retryDelayMilliseconds, Math.max(0, deadline - now())));
      continue;
    }

    let run = null;
    while (now() < deadline) {
      const runs = JSON.parse(gh(list));
      run = runs.filter(candidate => candidate.databaseId > lastID && candidate.displayTitle === title)
        .sort((a, b) => a.databaseId - b.databaseId)[0];
      if (run?.status === "completed") break;
      await pause(Math.min(10_000, Math.max(0, deadline - now())));
    }
    if (!run) {
      throw new Error(`Feed synchronization ${mode} exceeded its bounded wait; inspect the private workflow before retrying`);
    }
    if (run.conclusion === "success") return { mode, result: "passed" };

    lastError = new Error(`Feed synchronization ${mode} did not succeed`);
    if (attempt < attempts) await pause(Math.min(retryDelayMilliseconds, Math.max(0, deadline - now())));
  }
  throw lastError ?? new Error(`Feed synchronization ${mode} exceeded its bounded wait; inspect the private workflow before retrying`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2);
  const mode = args[0] === "--preflight" ? (args.shift(), "preflight") : "sync";
  if (args.length !== 1 || !process.env.GH_TOKEN) {
    console.error("Usage: GH_TOKEN=<scoped feed-sync credential> node scripts/sync-update-feeds.mjs [--preflight] <public-tag>");
    process.exitCode = 1;
  } else {
    try { console.log(JSON.stringify(await syncUpdateFeeds({ tag: args[0], mode }))); }
    catch (error) { console.error(error.message); process.exitCode = 1; }
  }
}
