import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { parseSubscription, wants } from "./subscriptions.js";

/**
 * Kickoff reminders (docs/roadmap.md §4; Julien, 2026-12-13): a push to the
 * iPhone or iPad 15 minutes before a game of the viewer's teams starts, or a
 * race of a series whose driver or rider they follow; and before any other
 * game they rang the bell on, unless they silenced that one game.
 *
 * A device that wants them is sent here (`PUT /v1/reminders`) with what that
 * takes: its push token, the keys of the teams it follows (`teams.js`), the
 * games it added and the games it silenced, the countries whose channel the
 * reminder names, and the few competitions' names its language says
 * otherwise. Any of the viewer's devices may send it, the television
 * included, from what their iCloud shares. Nothing else: no name, no
 * account, no address. It is kept in one file until the device turns
 * reminders off (`DELETE`), Apple says the app is gone from it, or it goes
 * six months without a word.
 *
 * Once a minute the games kept by the schedulers are looked over, without a
 * request to any provider: one starting in 15 to 5 minutes is pushed to each
 * device that wants it and has not had it. The words are the app's, in the
 * device's language (`loc-key` names a string of the app's catalogue); the
 * proxy sends only the names, the minutes and the channel.
 */

/** How long before the start the push goes. */
const LEAD = 15 * 60e3;
/** Nearer the start than this, it no longer goes: the game was found, or its time moved, too late. */
export const LAST = 5 * 60e3;
/** A device not heard from in this long is forgotten. */
export const FORGET = 180 * 86400e3;
/** A token Apple called gone is refused this long: no device gets it back. */
const GONE = 30 * 86400e3;
/** Past this many devices, or this much written, the one heard from longest ago makes room. */
export const MAX_DEVICES = 50_000;
export const MAX_BYTES = 32 * 1024 * 1024;
const TICK = 60e3;
/** A device's change waits this long to reach the disk, with the others made meanwhile. */
const SAVE_AFTER = 5e3;
/** Pushes in flight at once. */
const WIDE = 20;

/** When it starts: a race weekend's race, a game's kickoff. */
export function startOf(e) {
  const race = e.kind === "race" ? e.sessions?.find((s) => s.kind === "race")?.start : undefined;
  return Date.parse(race ?? e.start);
}

/**
 * The push: the two sides or the race over it, then "Starts in 15 min ·
 * Ligue 1 · Canal+" in the device's language, the channel the first of its
 * countries with one lists. `event` takes a tap to the game's page.
 */
export function payload(e, { countries, names = {} }, { now, broadcastsFor }) {
  const minutes = Math.max(1, Math.round((startOf(e) - now) / 60e3));
  const by = broadcastsFor?.(e) ?? {};
  const channel = countries.map((c) => by[c]?.[0]).find(Boolean);
  const title = e.kind === "race" ? e.name : [e.home?.name, e.away?.name].filter(Boolean).join(" – ");
  const league = e.league?.name ?? "";
  const args = [String(minutes), names[league] ?? league];
  if (channel) args.push(channel);
  return {
    aps: {
      alert: { title, "loc-key": channel ? "reminder.bodyChannel" : "reminder.body", "loc-args": args },
      sound: "default",
      "thread-id": e.id,
    },
    event: e.id,
  };
}

export class Reminders {
  /**
   * @param file where the devices and the reminders sent are kept
   * @param events the games and races kept by the schedulers, now
   * @param broadcastsFor a game's channels by country (`broadcasts.js`)
   * @param push `apns.js`'s sender, or nothing until the push key is in place
   */
  constructor({ file, events, broadcastsFor, push, now = Date.now, log = () => {}, maxDevices = MAX_DEVICES, maxBytes = MAX_BYTES }) {
    Object.assign(this, { file, events, broadcastsFor, push, now, log, maxDevices, maxBytes });
    /** token -> { follow, on, off, countries, names, seen, size }, the one heard from longest ago first */
    this.devices = new Map();
    this.bytes = 0;
    /** "id|start" -> { at, to: Set(token) }: who had a game's reminder, again if its time moves */
    this.sent = new Map();
    /** token -> when Apple called it gone */
    this.gone = new Map();
    this.dirty = false;
    this.load();
  }

  load() {
    try {
      const raw = JSON.parse(readFileSync(this.file, "utf8"));
      for (const [token, d] of Object.entries(raw.devices ?? {})) {
        const clean = parseSubscription({ ...d, token });
        if (clean) this.keep(clean, d.seen ?? this.now());
      }
      for (const [mark, r] of Object.entries(raw.sent ?? {})) this.sent.set(mark, { at: r.at, to: new Set(r.to) });
      this.gone = new Map(Object.entries(raw.gone ?? {}));
    } catch { /* none yet */ }
  }

  save() {
    clearTimeout(this.saveTimer);
    this.saveTimer = undefined;
    if (!this.dirty) return;
    mkdirSync(dirname(this.file), { recursive: true });
    const devices = Object.fromEntries([...this.devices].map(([token, { size, ...d }]) => [token, d]));
    const sent = Object.fromEntries([...this.sent].map(([mark, r]) => [mark, { at: r.at, to: [...r.to] }]));
    writeFileSync(`${this.file}.tmp`, JSON.stringify({ devices, sent, gone: Object.fromEntries(this.gone) }), { mode: 0o600 });
    renameSync(`${this.file}.tmp`, this.file);
    this.dirty = false;
  }

  saveSoon() {
    this.dirty = true;
    if (this.saveTimer) return;
    this.saveTimer = setTimeout(() => this.save(), SAVE_AFTER);
    this.saveTimer.unref?.();
  }

  /** A device's choices, last in the list as the one heard from last; the first make room. */
  keep({ token, ...choices }, seen) {
    this.drop(token);
    const size = token.length + JSON.stringify(choices).length;
    while (this.devices.size && (this.devices.size >= this.maxDevices || this.bytes + size > this.maxBytes)) {
      this.drop(this.devices.keys().next().value);
    }
    this.devices.set(token, { ...choices, seen, size });
    this.bytes += size;
  }

  drop(token) {
    const d = this.devices.get(token);
    if (!d) return;
    this.devices.delete(token);
    this.bytes -= d.size;
  }

  /**
   * A device's choices, replacing what it sent before: "ok", or "gone" for
   * a token Apple called gone. `known`: sent by another of the viewer's
   * devices, it only updates a phone that subscribed itself ("unknown"
   * otherwise), so a phone that turned reminders off stays off.
   */
  subscribe(sub, { known = false } = {}) {
    if (this.gone.has(sub.token)) return "gone";
    if (known && !this.devices.has(sub.token)) return "unknown";
    this.keep(sub, this.now());
    this.saveSoon();
    return "ok";
  }

  /** Reminders off on that device: it is forgotten. */
  forget(token) {
    const t = String(token ?? "").toLowerCase();
    if (!this.devices.has(t)) return;
    this.drop(t);
    this.saveSoon();
  }

  /** The games and races starting in 15 to 5 minutes; a cancelled race is not one. */
  due(now = this.now()) {
    return this.events().filter((e) => {
      const state = e.status?.state;
      // A race weekend is under way before its race; a game, only once it kicks off.
      if (e.kind === "race" ? state === "final" || state === "other" : state !== "scheduled") return false;
      const left = startOf(e) - now;
      return left <= LEAD && left >= LAST;
    });
  }

  /** One look at the clock: what is due goes to whoever has not had it, and the old is let go. */
  async tick() {
    if (this.running) return;
    this.running = true;
    try {
      const now = this.now();
      // Without the push key nothing is marked either: a key put in place
      // within a game's window still serves it.
      for (const e of this.push ? this.due(now) : []) await this.remind(e, now);
      this.prune(now);
      this.save();
    } catch (err) {
      this.log(`reminders: ${err.message}`);
    } finally {
      this.running = false;
    }
  }

  async remind(e, now) {
    const mark = `${e.id}|${startOf(e)}`;
    const record = this.sent.get(mark) ?? { at: now, to: new Set() };
    const to = [...this.devices].filter(([token, d]) => !record.to.has(token) && wants(d, e));
    if (!to.length) return;
    this.sent.set(mark, record);
    this.dirty = true;
    let delivered = 0;
    const failed = new Set();
    for (let i = 0; i < to.length; i += WIDE) {
      await Promise.all(to.slice(i, i + WIDE).map(async ([token, d]) => {
        const out = await this.push.send(token, payload(e, d, { now, broadcastsFor: this.broadcastsFor }), { expiration: startOf(e), collapseId: e.id });
        if (out.status === 200) {
          delivered++;
          record.to.add(token);
        } else if (out.gone) {
          this.drop(token);
          this.gone.set(token, now);
        } else {
          // Tried again at the next minute, while the game is still in its window.
          failed.add(`${out.status} ${out.reason ?? ""}`.trim());
        }
      }));
    }
    this.log(`reminders: ${e.id} to ${delivered} of ${to.length} devices${failed.size ? ` (${[...failed].join(", ")})` : ""}`);
  }

  prune(now) {
    const old = (map, age) => {
      for (const [key, value] of map) {
        if (now - (value.at ?? value) > age) {
          map.delete(key);
          this.dirty = true;
        }
      }
    };
    old(this.sent, 86400e3);
    old(this.gone, GONE);
    for (const [token, d] of this.devices) {
      if (now - d.seen > FORGET) {
        this.drop(token);
        this.dirty = true;
      }
    }
  }

  start() {
    const loop = () => {
      this.timer = setTimeout(() => this.tick().finally(loop), TICK);
      this.timer.unref?.();
    };
    loop();
  }

  stop() {
    clearTimeout(this.timer);
    this.push?.close();
    this.save();
  }
}
