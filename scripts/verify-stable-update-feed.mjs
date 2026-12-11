import { pathToFileURL } from "node:url";

const defaultRepository = "HD838A/remote-mic-app";
const defaultAppcasts = ["appcast.xml", "appcast-intel.xml"];
const stableChannelBaseURL = "https://download.sayall.app/mac/channels/stable";

async function fetchBytes(url, fetchImpl) {
  const response = await fetchImpl(url, { redirect: "follow" });
  if (!response.ok) throw new Error(`HTTP ${response.status} for ${url}`);
  return Buffer.from(await response.arrayBuffer());
}

export async function verifyStableUpdateFeed({
  tag,
  repository = defaultRepository,
  appcasts = defaultAppcasts,
  fetchImpl = fetch,
  sleep = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds)),
  maxAttempts = 20,
  retryDelayMilliseconds = 6_000,
}) {
  if (!/^v\d+\.\d+\.\d+$/.test(tag ?? "")) {
    throw new Error("A valid public release tag is required");
  }
  if (!Number.isInteger(maxAttempts) || maxAttempts < 1) {
    throw new Error("maxAttempts must be a positive integer");
  }

  for (const appcast of appcasts) {
    const expected = await fetchBytes(
      `https://github.com/${repository}/releases/download/${tag}/${appcast}`,
      fetchImpl,
    );

    let lastError;
    for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
      try {
        const actual = await fetchBytes(`${stableChannelBaseURL}/${appcast}`, fetchImpl);
        if (actual.equals(expected)) {
          lastError = undefined;
          break;
        }
        lastError = new Error(
          `Cloudflare stable channel bytes differ from the fixed tag asset: ${appcast}`,
        );
      } catch {
        // Do not copy remote bodies or headers into the public release log.
        lastError = new Error(`Cloudflare stable channel is unavailable: ${appcast}`);
      }
      if (attempt < maxAttempts) await sleep(retryDelayMilliseconds);
    }

    if (lastError) throw lastError;
  }

  return { tag, appcasts: [...appcasts] };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2);
  if (args.length !== 1) {
    console.error("Usage: node scripts/verify-stable-update-feed.mjs <public-tag>");
    process.exitCode = 1;
  } else {
    try {
      const result = await verifyStableUpdateFeed({
        tag: args[0],
        repository: process.env.GITHUB_REPOSITORY || defaultRepository,
      });
      console.log(JSON.stringify(result));
    } catch (error) {
      console.error(error.message);
      process.exitCode = 1;
    }
  }
}
