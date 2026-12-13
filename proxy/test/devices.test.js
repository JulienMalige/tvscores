import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Devices, FORGET } from "../src/devices.js";

const TOKEN = "ab".repeat(32);
const OTHER = "cd".repeat(32);
const THIRD = "ef".repeat(32);
const T0 = Date.parse("2026-12-13T18:00:00Z");
const DAY = 86400e3;
const device = (token, over = {}) => ({ token, follow: [], on: [], off: [], countries: [], names: {}, ...over });
const fresh = (over = {}) => new Devices({ file: join(mkdtempSync(join(tmpdir(), "devices-")), "reminders.json"), now: () => T0, ...over });

test("when full, a device never delivered a reminder makes room, the one heard from longest ago first; a phone in use stays", () => {
  const book = fresh({ maxDevices: 2 });
  book.subscribe(device(TOKEN));
  book.subscribe(device(OTHER));
  book.subscribe(device(TOKEN, { countries: ["FR"] })); // heard from again
  book.subscribe(device(THIRD));
  assert.deepEqual([...book.devices.keys()], [TOKEN, THIRD], "the one heard from longest ago");
  book.confirm(TOKEN);
  book.subscribe(device(OTHER));
  assert.deepEqual([...book.devices.keys()], [TOKEN, OTHER], "the stranger goes, not the phone a reminder reached, though heard from before it");
  book.subscribe(device(TOKEN, { countries: ["BR"] }));
  assert.equal(book.devices.get(TOKEN).confirmed, true, "and stays so across its own updates");
});

test("Apple's word that a token is gone holds against the viewer's other devices; the phone's own PUT clears it", () => {
  const book = fresh();
  book.subscribe(device(TOKEN));
  book.goneFrom(TOKEN, T0);
  assert.equal(book.subscribe(device(TOKEN), { known: true }), "gone");
  assert.equal(book.subscribe(device(OTHER), { known: true }), "unknown", "nor may another device subscribe a phone");
  assert.equal(book.subscribe(device(TOKEN)), "ok", "the app is there, and asks");
  assert.equal(book.gone.has(TOKEN), false);
  assert.equal(book.subscribe(device(TOKEN, { on: ["football:tsdb:1"] }), { known: true }), "ok");
});

test("a device turned off is written at once, before the phone is told", () => {
  const book = fresh();
  book.subscribe(device(TOKEN));
  book.save();
  book.forget(TOKEN.toUpperCase());
  assert.equal(JSON.parse(readFileSync(book.file, "utf8")).devices[TOKEN], undefined);
});

test("a disk that refuses the file is logged, and the proxy goes on", () => {
  const dir = mkdtempSync(join(tmpdir(), "devices-"));
  writeFileSync(join(dir, "not-a-directory"), "");
  const logged = [];
  const book = new Devices({ file: join(dir, "not-a-directory", "reminders.json"), log: (line) => logged.push(line) });
  book.subscribe(device(TOKEN));
  assert.doesNotThrow(() => book.save());
  assert.match(logged[0], /^reminders: not saved/);
});

test("a device silent for six months is forgotten, a reminder sent a day ago and Apple's word a month old let go", () => {
  const book = fresh();
  book.subscribe(device(TOKEN));
  book.sent.set("football:tsdb:1|0", { at: T0, to: new Set([TOKEN]) });
  book.gone.set(OTHER, T0);
  book.prune(T0 + DAY + 60e3);
  assert.deepEqual([book.devices.size, book.sent.size, book.gone.size], [1, 0, 1]);
  book.prune(T0 + FORGET + 60e3);
  assert.deepEqual([book.devices.size, book.gone.size], [0, 0]);
});

test("a file holding records of another shape is read, and they age as the others", () => {
  const { file } = fresh();
  writeFileSync(file, JSON.stringify({
    devices: { [TOKEN]: { follow: ["football:lyon"], seen: T0 } },
    sent: { "football:tsdb:1|0": T0, "football:tsdb:2|0": { to: [] } },
    gone: { [OTHER]: "x" },
  }));
  const book = new Devices({ file, now: () => T0 });
  assert.deepEqual(book.devices.get(TOKEN).follow, ["football:lyon"]);
  assert.deepEqual([...book.sent.keys()], ["football:tsdb:1|0"], "a bare time is a record; one with no time is not");
  assert.equal(book.gone.size, 0);
  book.prune(T0 + 2 * DAY);
  assert.equal(book.sent.size, 0);
});
