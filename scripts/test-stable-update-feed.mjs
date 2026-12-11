import test from "node:test";
import assert from "node:assert/strict";
import { verifyStableUpdateFeed } from "./verify-stable-update-feed.mjs";

const fixedBytes = {
  "appcast.xml": Buffer.from("<rss>stable-appcast</rss>"),
  "appcast-intel.xml": Buffer.from("<rss>stable-appcast-intel</rss>"),
};

function response(bytes, status = 200) {
  return {
    ok: status >= 200 && status < 300,
    status,
    arrayBuffer: async () => bytes,
  };
}

function appcastName(url) {
  return url.split("/").pop();
}

let sleeps = 0;
const noSleep = async () => { sleeps += 1; };

test("stable channel must match both fixed tag appcasts", async () => {
  sleeps = 0;
  const calls = [];
  const fetchImpl = async url => {
    calls.push(url);
    return response(fixedBytes[appcastName(url)]);
  };

  const result = await verifyStableUpdateFeed({ tag: "v2.0.21", fetchImpl, sleep: noSleep });

  assert.deepEqual(result, { tag: "v2.0.21", appcasts: ["appcast.xml", "appcast-intel.xml"] });
  assert.equal(sleeps, 0);
  assert.deepEqual(calls, [
    "https://github.com/HD838A/remote-mic-app/releases/download/v2.0.21/appcast.xml",
    "https://download.sayall.app/mac/channels/stable/appcast.xml",
    "https://github.com/HD838A/remote-mic-app/releases/download/v2.0.21/appcast-intel.xml",
    "https://download.sayall.app/mac/channels/stable/appcast-intel.xml",
  ]);
});

test("bounded retry accepts a channel that propagates after the first attempt", async () => {
  sleeps = 0;
  const channelAttempts = new Map();
  const fetchImpl = async url => {
    const name = appcastName(url);
    if (url.startsWith("https://download.sayall.app/")) {
      const attempt = (channelAttempts.get(name) ?? 0) + 1;
      channelAttempts.set(name, attempt);
      return response(attempt === 1 ? Buffer.from("stale") : fixedBytes[name]);
    }
    return response(fixedBytes[name]);
  };

  const result = await verifyStableUpdateFeed({
    tag: "v2.0.21",
    fetchImpl,
    sleep: noSleep,
    retryDelayMilliseconds: 10,
  });

  assert.deepEqual(result.appcasts, ["appcast.xml", "appcast-intel.xml"]);
  assert.equal(channelAttempts.get("appcast.xml"), 2);
  assert.equal(channelAttempts.get("appcast-intel.xml"), 2);
  assert.equal(sleeps, 2);
});

test("bounded retry fails clearly when the channel never matches", async () => {
  sleeps = 0;
  const fetchImpl = async url => {
    const name = appcastName(url);
    if (url.startsWith("https://download.sayall.app/")) return response(Buffer.from("stale"));
    return response(fixedBytes[name]);
  };

  await assert.rejects(
    verifyStableUpdateFeed({
      tag: "v2.0.21",
      fetchImpl,
      sleep: noSleep,
      maxAttempts: 3,
      retryDelayMilliseconds: 10,
    }),
    /Cloudflare stable channel bytes differ from the fixed tag asset: appcast\.xml/,
  );
  assert.equal(sleeps, 2);
});

test("channel HTTP failures are retried without leaking response details", async () => {
  sleeps = 0;
  let channelCalls = 0;
  const fetchImpl = async url => {
    const name = appcastName(url);
    if (url.startsWith("https://download.sayall.app/")) {
      channelCalls += 1;
      if (channelCalls === 1) return response(Buffer.from("private body"), 503);
      return response(fixedBytes[name]);
    }
    return response(fixedBytes[name]);
  };

  await verifyStableUpdateFeed({ tag: "v2.0.21", fetchImpl, sleep: noSleep });
  assert.equal(channelCalls, 3);
  assert.equal(sleeps, 1);
});

test("a missing fixed tag appcast fails before the channel is queried", async () => {
  const calls = [];
  const fetchImpl = async url => {
    calls.push(url);
    return response(Buffer.from(""), 404);
  };

  await assert.rejects(
    verifyStableUpdateFeed({ tag: "v2.0.21", fetchImpl, sleep: noSleep }),
    /HTTP 404 for .*releases\/download\/v2\.0\.21\/appcast\.xml/,
  );
  assert.equal(calls.filter(url => url.startsWith("https://download.sayall.app/")).length, 0);
});

test("an invalid tag stops before any network request", async () => {
  const calls = [];
  const fetchImpl = async url => {
    calls.push(url);
    return response(fixedBytes["appcast.xml"]);
  };

  await assert.rejects(
    verifyStableUpdateFeed({ tag: "v2.0.21;rm", fetchImpl, sleep: noSleep }),
    /valid public release tag/,
  );
  assert.equal(calls.length, 0);
});
