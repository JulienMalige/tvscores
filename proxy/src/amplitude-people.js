import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { gunzipSync, inflateRawSync } from "node:zlib";

/**
 * Who comes back, from Amplitude's raw events (Julien, 2026-11-23: "what
 * would be the definition of an active user?", then "it should be important
 * to exclude me"). Only the viewers who said yes are in it.
 *
 * A person is Amplitude's user id where the device sent one (the number one
 * Apple ID's devices share through iCloud, `SharedPerson` in the app, from
 * 1.2), else the device. An active person opened the app on 3 different
 * days or more in the last 14, São Paulo days: a scores app is opened on
 * match days, and three in a fortnight is a habit, not a look.
 *
 * Julien's own use is left out: the user ids in
 * `~/.config/tvscores/internal-users`, one per line, and every device that
 * ever sent one of them. His use from before his devices sent a user id
 * cannot be told apart and stays in.
 */
const DAY = 864e5;
const TTL = 3600e3;
const ACTIVE_DAYS = 3;
const ACTIVE_WINDOW = 14;
/** São Paulo, without daylight saving since 2019. */
const spDay = (t) => new Date(t - 3 * 3600e3).toISOString().slice(0, 10);

/** The user ids to leave out, or none when the file is missing. */
function internalUsers(file = join(homedir(), ".config/tvscores/internal-users")) {
  try {
    return new Set(readFileSync(file, "utf8").split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#")));
  } catch {
    return new Set();
  }
}

/** The figures, from events `{ user_id, device_id, event_time }`. */
export function people(events, { exclude = new Set(), now = Date.now() } = {}) {
  const leftOut = new Set(events.filter((e) => exclude.has(e.user_id)).map((e) => e.device_id));
  // A device that later sent a user id counts as that person from its first event.
  const personOf = new Map();
  for (const e of events) if (e.user_id && e.device_id) personOf.set(e.device_id, e.user_id);
  const days = new Map();
  for (const e of events) {
    if (exclude.has(e.user_id) || leftOut.has(e.device_id)) continue;
    const who = e.user_id || personOf.get(e.device_id) || e.device_id;
    if (!who) continue;
    const t = Date.parse(`${String(e.event_time).replace(" ", "T")}Z`);
    if (!Number.isFinite(t)) continue;
    (days.get(who) ?? days.set(who, new Set()).get(who)).add(spDay(t));
  }
  const today = spDay(now);
  const since = (n) => spDay(now - (n - 1) * DAY);
  let thisMonth = 0, active = 0, returning = 0;
  for (const set of days.values()) {
    const list = [...set];
    if (list.some((d) => d.slice(0, 7) === today.slice(0, 7))) thisMonth++;
    if (list.filter((d) => d >= since(ACTIVE_WINDOW)).length >= ACTIVE_DAYS) active++;
    if (list.filter((d) => d >= since(30)).length >= 2) returning++;
  }
  return { thisMonth, active, returning, people: days.size };
}

/** The files of a zip, by name: Amplitude's export is a zip of gzipped JSON lines. */
export function unzip(buffer) {
  const end = buffer.lastIndexOf(Buffer.from([0x50, 0x4b, 0x05, 0x06]));
  if (end < 0) throw new Error("not a zip");
  const count = buffer.readUInt16LE(end + 10);
  let at = buffer.readUInt32LE(end + 16);
  const files = {};
  for (let i = 0; i < count; i++) {
    const method = buffer.readUInt16LE(at + 10);
    const size = buffer.readUInt32LE(at + 20);
    const nameLength = buffer.readUInt16LE(at + 28);
    const extra = buffer.readUInt16LE(at + 30);
    const comment = buffer.readUInt16LE(at + 32);
    const local = buffer.readUInt32LE(at + 42);
    const name = buffer.toString("utf8", at + 46, at + 46 + nameLength);
    const start = local + 30 + buffer.readUInt16LE(local + 26) + buffer.readUInt16LE(local + 28);
    const data = buffer.subarray(start, start + size);
    if (!name.endsWith("/")) files[name] = method === 8 ? inflateRawSync(data) : data;
    at += 46 + nameLength + extra + comment;
  }
  return files;
}

/** The last 30 days' events from Amplitude's Export API, asked when the page opens and kept an hour. */
export function amplitudePeople({ key, secret, fetch = globalThis.fetch, now = Date.now, exclude = () => internalUsers() }) {
  const auth = `Basic ${Buffer.from(`${key}:${secret}`).toString("base64")}`;
  const hour = (t) => new Date(t).toISOString().slice(0, 13).replaceAll("-", "");
  let held;
  return async function summary() {
    if (held && now() - held.at < TTL) return held.value;
    const res = await fetch(`https://amplitude.com/api/2/export?start=${hour(now() - 31 * DAY)}&end=${hour(now())}`,
      { headers: { authorization: auth }, signal: AbortSignal.timeout(60e3) });
    // No event in the window: Amplitude answers 404.
    const events = [];
    if (res.status !== 404) {
      if (!res.ok) throw new Error(`amplitude export answered ${res.status}`);
      for (const data of Object.values(unzip(Buffer.from(await res.arrayBuffer())))) {
        for (const line of gunzipSync(data).toString("utf8").split("\n")) {
          if (!line) continue;
          const e = JSON.parse(line);
          events.push({ user_id: e.user_id, device_id: e.device_id, event_time: e.event_time });
        }
      }
    }
    held = { at: now(), value: people(events, { exclude: exclude(), now: now() }) };
    return held.value;
  };
}
