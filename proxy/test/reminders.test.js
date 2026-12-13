import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Reminders, payload, LAST, FORGET } from "../src/reminders.js";
import { parseSubscription, wants, SUBSCRIBES_PER_CLIENT } from "../src/subscriptions.js";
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
    names: { "Six Nations Championship": "Tournoi des Six Nations", "Rugby World Cup": 3, "x": "y".repeat(81) },
  });
  assert.deepEqual(sub, {
    token: TOKEN, follow: ["football:paris-saint-germain"], on: ["f1:ocb:5df7b804-f7bd-48d5-9bbe-07db372ed72f"], off: [], countries: ["FR", "US"],
    names: { "Six Nations Championship": "Tournoi des Six Nations" },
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

test("the push names the two sides, the minutes, the competition in the device's words, and the channel of the first country that has one", () => {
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
  const sixNations = game({ league: { name: "Six Nations Championship" } });
  const french = payload(sixNations, device({ names: { "Six Nations Championship": "Tournoi des Six Nations" } }), { now: T0 });
  assert.equal(french.aps.alert["loc-args"][1], "Tournoi des Six Nations");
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

test("a bell rung, or leave given, inside the window still has its reminder", async () => {
  const { reminders, sent, clock } = harness([game({ home: { name: "Lyon" } })]);
  await reminders.tick();
  clock.now = T0 + 3 * MIN;
  reminders.subscribe({ token: TOKEN, ...device({ on: ["football:tsdb:1"] }) });
  await reminders.tick();
  assert.deepEqual(sent.map((s) => s.token), [TOKEN]);
});

test("nothing goes for a game too near, started, put off, or a race weekend over or cancelled", async () => {
  const late = new Date(T0 + LAST - MIN).toISOString();
  const { reminders, sent } = harness([
    game({ start: late }),
    game({ id: "football:tsdb:3", status: { state: "live" } }),
    game({ id: "football:tsdb:4", status: { state: "other", detail: "Postponed" } }),
    race({ status: { state: "final" } }),
    race({ id: "f1:ocb:bahrain", status: { state: "other", detail: "Cancelled" } }),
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

test("a device Apple says is gone is forgotten and refused after; one that fails is tried again the next minute", async () => {
  const { reminders, sent, clock } = harness([game()], { answer: (token) => (token === TOKEN ? { status: 410, gone: true } : { status: 500 }) });
  reminders.subscribe({ token: TOKEN, ...device({ follow: ["football:paris-saint-germain"] }) });
  reminders.subscribe({ token: OTHER, ...device({ follow: ["football:paris-saint-germain"] }) });
  await reminders.tick();
  assert.deepEqual([...reminders.devices.keys()], [OTHER]);
  assert.equal(reminders.subscribe({ token: TOKEN, ...device() }), "gone", "the app never gets that token back");
  clock.now = T0 + MIN;
  await reminders.tick();
  assert.deepEqual(sent.map((s) => s.token), [TOKEN, OTHER, OTHER]);
});

test("without the push key the devices are kept and nothing is marked: a key put in place within the window still serves the game", async () => {
  const { reminders, sent } = harness([game()], { push: false });
  reminders.subscribe({ token: TOKEN, ...device({ follow: ["football:paris-saint-germain"] }) });
  await reminders.tick();
  assert.equal(reminders.devices.size, 1);
  assert.equal(reminders.sent.size, 0);
  reminders.push = { send: async (token, body) => (sent.push({ token, body }), { status: 200 }), close() {} };
  await reminders.tick();
  assert.equal(sent.length, 1);
});

test("devices and the reminders sent survive a restart, in a file only the proxy reads", async () => {
  const { reminders } = harness([game()]);
  reminders.subscribe({ token: TOKEN, ...device({ follow: ["football:paris-saint-germain"], countries: ["FR"] }) });
  await reminders.tick();
  assert.equal(statSync(reminders.file).mode & 0o777, 0o600);
  const sent = [];
  const again = new Reminders({ file: reminders.file, events: () => [game()], now: () => T0, push: { send: async (t) => (sent.push(t), { status: 200 }), close() {} } });
  assert.deepEqual(again.devices.get(TOKEN).countries, ["FR"]);
  await again.tick();
  assert.equal(sent.length, 0, "already reminded");
  again.forget(TOKEN.toUpperCase());
  again.save();
  assert.equal(new Reminders({ file: reminders.file, events: () => [] }).devices.size, 0, "turned off is forgotten");
});

test("a device silent for six months is forgotten", async () => {
  const { reminders, clock } = harness([]);
  reminders.subscribe({ token: TOKEN, ...device() });
  clock.now = T0 + FORGET + MIN;
  await reminders.tick();
  assert.equal(reminders.devices.size, 0);
});

test("when full, the device heard from longest ago makes room for a new one", () => {
  const reminders = new Reminders({ file: join(mkdtempSync(join(tmpdir(), "reminders-")), "r.json"), events: () => [], maxDevices: 2 });
  const third = "ef".repeat(32);
  reminders.subscribe({ token: TOKEN, ...device() });
  reminders.subscribe({ token: OTHER, ...device() });
  reminders.subscribe({ token: TOKEN, ...device({ countries: ["FR"] }) }); // heard from again
  reminders.subscribe({ token: third, ...device() });
  assert.deepEqual([...reminders.devices.keys()], [TOKEN, third]);
});

test("the app subscribes with PUT and stops with DELETE, another device updates with PATCH; one address may not flood it", async () => {
  const { reminders } = harness([]);
  const s = await serve({ reminders });
  const call = (method, body, ip = "203.0.113.1") =>
    fetch(`http://127.0.0.1:${s.port}/v1/reminders`, { method, body: JSON.stringify(body), headers: { "cf-connecting-ip": ip } });
  try {
    assert.equal((await call("PUT", { token: "x" })).status, 400);
    assert.equal((await fetch(`http://127.0.0.1:${s.port}/v1/reminders`, { method: "PUT", body: "{" })).status, 400);
    assert.equal((await call("PUT", { token: TOKEN, follow: ["football:paris-saint-germain"] })).status, 200);
    assert.deepEqual(reminders.devices.get(TOKEN).follow, ["football:paris-saint-germain"]);
    assert.equal((await call("DELETE", { token: TOKEN })).status, 200);
    assert.equal(reminders.devices.size, 0);
    assert.equal((await s.get("/v1/reminders")).status, 404, "nothing to read");
    assert.equal((await call("PATCH", { token: TOKEN, on: ["football:tsdb:1"] })).status, 404, "another device cannot subscribe a phone");
    assert.equal((await call("PUT", { token: TOKEN })).status, 200);
    assert.equal((await call("PATCH", { token: TOKEN, on: ["football:tsdb:1"] })).status, 200, "but updates one that did");
    assert.deepEqual(reminders.devices.get(TOKEN).on, ["football:tsdb:1"]);
    reminders.gone.set(OTHER, T0);
    assert.equal((await call("PUT", { token: OTHER })).status, 410, "a token Apple called gone");
    const statuses = [];
    for (let i = 0; i < SUBSCRIBES_PER_CLIENT; i++) statuses.push((await call("PUT", { token: TOKEN })).status);
    assert.equal(statuses.at(-1), 429, "past its share a minute");
    assert.equal((await call("PUT", { token: TOKEN }, "203.0.113.2")).status, 200, "another address is not held back");
  } finally {
    await s.close();
  }
});
