import test from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http2";
import { generateKeyPairSync, createVerify } from "node:crypto";
import { mkdtempSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Reminders, parseSubscription, wants, payload, LEAD, LAST, FORGET } from "../src/reminders.js";
import { apnsSender, providerToken } from "../src/apns.js";
import { serve } from "./helpers/serve.js";

const TOKEN = "ab".repeat(32);
const OTHER = "cd".repeat(32);
const T0 = Date.parse("2026-12-13T18:00:00Z");
const MIN = 60e3;

const game = (over = {}) => ({
  id: "football:tsdb:1", sport: "football", kind: "match", league: { id: 4334, name: "Ligue 1" },
  start: new Date(T0 + 15 * MIN).toISOString(), status: { state: "scheduled" },
  home: { name: "Paris Saint-Germain" }, away: { name: "Marseille" }, ...over,
});
const race = (over = {}) => ({
  id: "f1:ocb:abc", sport: "f1", kind: "race", league: { name: "Formula 1" }, name: "Abu Dhabi Grand Prix",
  start: new Date(T0 + 15 * MIN).toISOString(), status: { state: "scheduled" },
  sessions: [{ kind: "qualifying", start: new Date(T0 - 86400e3).toISOString() }, { kind: "race", start: new Date(T0 + 15 * MIN).toISOString() }],
  ...over,
});
const device = (over = {}) => ({ follow: [], on: [], off: [], countries: [], ...over });

/** Reminders over these events, with a clock the test moves and a push that answers as told. */
function harness(events, { answer = () => ({ status: 200 }), push = true } = {}) {
  const clock = { now: T0 };
  const sent = [];
  const reminders = new Reminders({
    file: join(mkdtempSync(join(tmpdir(), "reminders-")), "reminders.json"),
    events: () => events,
    broadcastsFor: (e) => e.by,
    push: push ? { send: async (token, body, opts) => (sent.push({ token, body, opts }), answer(token)), close() {} } : undefined,
    now: () => clock.now,
  });
  return { reminders, sent, clock };
}

test("a subscription is a push token and lists of keys, cleaned", () => {
  assert.equal(parseSubscription(null), undefined);
  assert.equal(parseSubscription([]), undefined);
  assert.equal(parseSubscription({ token: "nothex" }), undefined, "a token is hex");
  assert.equal(parseSubscription({ token: "ab" }), undefined, "and long enough");
  const sub = parseSubscription({
    token: TOKEN.toUpperCase(),
    follow: ["football:paris-saint-germain", "football:paris-saint-germain", "<script>", 3],
    on: ["f1:ocb:5df7b804-f7bd-48d5-9bbe-07db372ed72f"], off: "football:tsdb:1",
    countries: ["FR", "br", "USA", "US"], name: "Julien",
  });
  assert.deepEqual(sub, {
    token: TOKEN, follow: ["football:paris-saint-germain"], on: ["f1:ocb:5df7b804-f7bd-48d5-9bbe-07db372ed72f"], off: [], countries: ["FR", "US"],
  }, "duplicates, odd values and anything else are dropped");
});

test("a device wants its teams' games, its drivers' races, and the games it rang for, less those it silenced", () => {
  const psg = device({ follow: ["football:paris-saint-germain"] });
  assert.ok(wants(psg, game()), "a followed side, by the key teams.js makes of its name");
  assert.ok(!wants(psg, game({ home: { name: "Lyon" } })), "neither side followed");
  assert.ok(!wants(device({ follow: ["football:paris-saint-germain"], off: ["football:tsdb:1"] }), game()), "silenced");
  assert.ok(wants(device({ on: ["football:tsdb:1"] }), game({ home: { name: "Lyon" } })), "rung for");
  assert.ok(wants(device({ follow: ["f1:k-antonelli"] }), race()), "a driver followed: every race of the series");
  assert.ok(!wants(device({ follow: ["motogp:m-bezzecchi"] }), race()), "another series");
});

test("the push names the two sides, the minutes, the competition, and the channel of the first country that has one", () => {
  const e = game({ by: { US: ["Peacock"], FR: ["Canal+", "beIN"] } });
  const body = payload(e, device({ countries: ["BR", "FR", "US"] }), { now: T0, broadcastsFor: (x) => x.by });
  assert.deepEqual(body, {
    aps: { alert: { title: "Paris Saint-Germain – Marseille", "loc-key": "reminder.bodyChannel", "loc-args": ["15", "Ligue 1", "Canal+"] }, sound: "default", "thread-id": "football:tsdb:1" },
    event: "football:tsdb:1",
  });
  const plain = payload(race(), device({ countries: ["FR"] }), { now: T0 + 2 * MIN });
  assert.equal(plain.aps.alert.title, "Abu Dhabi Grand Prix");
  assert.equal(plain.aps.alert["loc-key"], "reminder.body", "no channel known: the words without one");
  assert.deepEqual(plain.aps.alert["loc-args"], ["13", "Formula 1"]);
});

test("a game goes once, 15 minutes before, to the devices that want it", async () => {
  const { reminders, sent, clock } = harness([game(), game({ id: "football:tsdb:2", home: { name: "Lyon" } })]);
  reminders.subscribe({ token: TOKEN, ...device({ follow: ["football:paris-saint-germain"] }) });
  reminders.subscribe({ token: OTHER, ...device({ follow: ["football:lyon"] }) });
  clock.now = T0 - 2 * MIN; // 17 minutes before
  await reminders.tick();
  assert.equal(sent.length, 0, "too early");
  clock.now = T0;
  await reminders.tick();
  await reminders.tick();
  assert.deepEqual(sent.map((s) => [s.token, s.body.event]), [[TOKEN, "football:tsdb:1"], [OTHER, "football:tsdb:2"]], "each once");
  assert.equal(sent[0].opts.expiration, T0 + 15 * MIN, "Apple drops it once the game has begun");
  assert.equal(sent[0].opts.collapseId, "football:tsdb:1");
});

test("nothing goes for a game too near, started, put off, or a race weekend over", async () => {
  const late = new Date(T0 + LAST - MIN).toISOString();
  const { reminders, sent } = harness([
    game({ start: late }),
    game({ id: "football:tsdb:3", status: { state: "live" } }),
    game({ id: "football:tsdb:4", status: { state: "other", detail: "Postponed" } }),
    race({ status: { state: "final" } }),
  ]);
  reminders.subscribe({ token: TOKEN, ...device({ follow: ["football:paris-saint-germain", "f1:k-antonelli"] }) });
  await reminders.tick();
  assert.equal(sent.length, 0);
});

test("a race weekend under way still reminds its race, at the race's own time", async () => {
  const { reminders, sent } = harness([race({ start: new Date(T0 - 86400e3).toISOString(), status: { state: "live" } })]);
  reminders.subscribe({ token: TOKEN, ...device({ follow: ["f1:k-antonelli"] }) });
  await reminders.tick();
  assert.equal(sent.length, 1);
});

test("a kickoff moved later is reminded again at its new time", async () => {
  const e = game();
  const { reminders, sent, clock } = harness([e]);
  reminders.subscribe({ token: TOKEN, ...device({ follow: ["football:paris-saint-germain"] }) });
  await reminders.tick();
  e.start = new Date(T0 + 75 * MIN).toISOString();
  clock.now = T0 + 60 * MIN;
  await reminders.tick();
  assert.equal(sent.length, 2);
});

test("a device Apple says is gone is forgotten; one that fails once is kept", async () => {
  const { reminders } = harness([game()], { answer: (token) => (token === TOKEN ? { status: 410, gone: true } : { status: 500 }) });
  reminders.subscribe({ token: TOKEN, ...device({ follow: ["football:paris-saint-germain"] }) });
  reminders.subscribe({ token: OTHER, ...device({ follow: ["football:paris-saint-germain"] }) });
  await reminders.tick();
  assert.deepEqual([...reminders.devices.keys()], [OTHER]);
});

test("without the push key the devices are kept and the due games marked, so none goes late once it comes", async () => {
  const { reminders } = harness([game()], { push: false });
  reminders.subscribe({ token: TOKEN, ...device({ follow: ["football:paris-saint-germain"] }) });
  await reminders.tick();
  assert.equal(reminders.devices.size, 1);
  assert.equal(reminders.due().length, 0);
});

test("devices and the reminders sent survive a restart, in a file only the proxy reads", async () => {
  const { reminders } = harness([game()]);
  reminders.subscribe({ token: TOKEN, ...device({ follow: ["football:paris-saint-germain"], countries: ["FR"] }) });
  await reminders.tick();
  assert.equal(statSync(reminders.file).mode & 0o777, 0o600);
  const again = new Reminders({ file: reminders.file, events: () => [game()], now: () => T0 });
  assert.deepEqual(again.devices.get(TOKEN).countries, ["FR"]);
  assert.equal(again.due().length, 0, "already reminded");
  again.forget(TOKEN.toUpperCase());
  assert.equal(new Reminders({ file: reminders.file, events: () => [] }).devices.size, 0, "turned off is forgotten");
});

test("a device silent for six months is forgotten", async () => {
  const { reminders, clock } = harness([]);
  reminders.subscribe({ token: TOKEN, ...device() });
  clock.now = T0 + FORGET + MIN;
  await reminders.tick();
  assert.equal(reminders.devices.size, 0);
});

test("the app subscribes with PUT and stops with DELETE", async () => {
  const { reminders } = harness([]);
  const s = await serve({ reminders });
  const call = (method, body) => fetch(`http://127.0.0.1:${s.port}/v1/reminders`, { method, body: JSON.stringify(body) });
  try {
    assert.equal((await call("PUT", { token: "x" })).status, 400);
    assert.equal((await fetch(`http://127.0.0.1:${s.port}/v1/reminders`, { method: "PUT", body: "{" })).status, 400);
    assert.equal((await call("PUT", { token: TOKEN, follow: ["football:paris-saint-germain"] })).status, 200);
    assert.deepEqual(reminders.devices.get(TOKEN).follow, ["football:paris-saint-germain"]);
    assert.equal((await call("DELETE", { token: TOKEN })).status, 200);
    assert.equal(reminders.devices.size, 0);
    assert.equal((await s.get("/v1/reminders")).status, 404, "nothing to read");
  } finally {
    await s.close();
  }
});

test("Apple is sent a token signed with the push key, the app's topic, and the push", async () => {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const pem = privateKey.export({ type: "pkcs8", format: "pem" });
  const token = providerToken({ keyId: "ABCDE12345", teamId: "BNZ6TK345E", pem }, T0);
  const [head, claims, sig] = token.split(".");
  assert.deepEqual(JSON.parse(Buffer.from(head, "base64url")), { alg: "ES256", kid: "ABCDE12345" });
  assert.deepEqual(JSON.parse(Buffer.from(claims, "base64url")), { iss: "BNZ6TK345E", iat: T0 / 1000 });
  const verify = createVerify("SHA256");
  verify.update(`${head}.${claims}`);
  assert.ok(verify.verify({ key: publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(sig, "base64url")));

  // A stand-in for Apple: 200 for one device, 410 for the other.
  const seen = [];
  const apple = createServer();
  apple.on("stream", (stream, headers) => {
    let body = "";
    stream.on("data", (c) => (body += c));
    stream.on("end", () => {
      seen.push({ headers, body: JSON.parse(body) });
      const gone = headers[":path"].endsWith(OTHER);
      stream.respond({ ":status": gone ? 410 : 200 });
      stream.end(gone ? JSON.stringify({ reason: "Unregistered" }) : "");
    });
  });
  await new Promise((done) => apple.listen(0, "127.0.0.1", done));
  const push = apnsSender({ key: { keyId: "ABCDE12345", pem }, teamId: "BNZ6TK345E", topic: "com.julienmalige.tvscores", origin: `http://127.0.0.1:${apple.address().port}` });
  try {
    assert.deepEqual(await push.send(TOKEN, { aps: { alert: "x" } }, { expiration: T0 + LEAD, collapseId: "football:tsdb:1" }), { status: 200, reason: undefined, gone: false });
    assert.deepEqual(await push.send(OTHER, { aps: { alert: "x" } }), { status: 410, reason: "Unregistered", gone: true });
    const h = seen[0].headers;
    assert.equal(h[":path"], `/3/device/${TOKEN}`);
    assert.match(h.authorization, /^bearer [\w-]+\.[\w-]+\.[\w-]+$/);
    assert.equal(h["apns-topic"], "com.julienmalige.tvscores");
    assert.equal(h["apns-push-type"], "alert");
    assert.equal(h["apns-expiration"], String((T0 + LEAD) / 1000));
    assert.equal(h["apns-collapse-id"], "football:tsdb:1");
    assert.deepEqual(seen[0].body, { aps: { alert: "x" } });
  } finally {
    push.close();
    await new Promise((done) => apple.close(done));
  }
});
