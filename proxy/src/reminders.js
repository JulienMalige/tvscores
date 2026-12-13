import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { teamKey } from "./teams.js";

/**
 * Kickoff reminders (docs/roadmap.md §4; Julien, 2026-12-13): a push to the
 * iPhone or iPad 15 minutes before a game of the viewer's teams starts, or a
 * race of a series whose driver or rider they follow; and before any other
 * game they rang the bell on, unless they silenced that one game.
 *
 * Each device that wants them sends what that takes (`PUT /v1/reminders`):
 * its push token, the keys of the teams it follows (`teams.js`), the games it
 * added and the games it silenced, and the countries whose channel the
 * reminder names. Nothing else: no name, no account, no address. It is kept
 * in one file until the device turns reminders off (`DELETE`), Apple says
 * the app is gone from it, or it goes six months without a word.
 *
 * Once a minute the games kept by the schedulers are looked over, without a
 * request to any provider: one starting in the next 15 minutes, and not yet
 * reminded, is pushed to every device that wants it. The words are the
 * app's, in the device's language (`loc-key` names a string of the app's
 * catalogue); the proxy sends only the names, the minutes and the channel.
 */

/** How long before the start the push goes. */
export const LEAD = 15 * 60e3;
/** Nearer the start than this, it no longer goes: the game was found, or its time moved, too late. */
export const LAST = 5 * 60e3;
/** A device not heard from in this long is forgotten. */
export const FORGET = 180 * 86400e3;
/** Past this many devices a new one is turned away. */
export const MAX_DEVICES = 50_000;
/** Subscriptions taken a minute, across every device: a phone sends one at a launch or a change. */
export const SUBSCRIBES_PER_MIN = 600;
const MAX_LIST = 300;
const TICK = 60e3;
/** Pushes in flight at once. */
const WIDE = 20;

const TOKEN = /^[0-9a-f]{64,200}$/;
// A team's key ("football:paris-saint-germain") or a game's id ("football:tsdb:2508840", "f1:ocb:<uuid>").
const KEY = /^[a-z0-9]+:[A-Za-z0-9:._-]{1,150}$/;
const COUNTRY = /^[A-Z]{2}$/;

/** What a device sent, cleaned; undefined when it is not a subscription. */
export function parseSubscription(body) {
  if (!body || typeof body !== "object" || Array.isArray(body)) return undefined;
  const token = String(body.token ?? "").toLowerCase();
  if (!TOKEN.test(token)) return undefined;
  const list = (value, pattern, max = MAX_LIST) =>
    Array.isArray(value) ? [...new Set(value.filter((v) => typeof v === "string" && pattern.test(v)))].slice(0, max) : [];
  return { token, follow: list(body.follow, KEY), on: list(body.on, KEY), off: list(body.off, KEY), countries: list(body.countries, COUNTRY, 10) };
}

/** When it starts: a race weekend's race, a game's kickoff. */
export function startOf(e) {
  const race = e.kind === "race" ? e.sessions?.find((s) => s.kind === "race")?.start : undefined;
  return Date.parse(race ?? e.start);
}

/** Whether this device wants a reminder for this game or race. */
export function wants(device, e) {
  if (device.off.includes(e.id)) return false;
  if (device.on.includes(e.id)) return true;
  if (e.kind === "race") return device.follow.some((key) => key.startsWith(`${e.sport}:`));
  return [e.home, e.away].some((side) => side && device.follow.includes(teamKey(e.sport, side.name)));
}

/**
 * The push: the two sides or the race over it, then "Starts in 15 min ·
 * Ligue 1 · Canal+" in the device's language, the channel the first of its
 * countries with one lists. `event` takes a tap to the game's page.
 */
export function payload(e, { countries }, { now, broadcastsFor }) {
  const minutes = Math.max(1, Math.round((startOf(e) - now) / 60e3));
  const by = broadcastsFor?.(e) ?? {};
  const channel = countries.map((c) => by[c]?.[0]).find(Boolean);
  const title = e.kind === "race" ? e.name : [e.home?.name, e.away?.name].filter(Boolean).join(" – ");
  const args = [String(minutes), e.league?.name ?? ""];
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
  constructor({ file, events, broadcastsFor, push, now = Date.now, log = () => {} }) {
    Object.assign(this, { file, events, broadcastsFor, push, now, log });
    /** token -> { follow, on, off, countries, seen } */
    this.devices = new Map();
    /** "id|start" -> when it went: a game reminded once, again if its time moves. */
    this.sent = {};
    this.dirty = false;
    this.load();
  }

  load() {
    try {
      const raw = JSON.parse(readFileSync(this.file, "utf8"));
      for (const [token, d] of Object.entries(raw.devices ?? {})) {
        const clean = parseSubscription({ ...d, token });
        if (!clean) continue;
        const { token: _, ...choices } = clean;
        this.devices.set(token, { ...choices, seen: d.seen ?? this.now() });
      }
      this.sent = raw.sent ?? {};
    } catch { /* none yet */ }
  }

  save() {
    if (!this.dirty) return;
    mkdirSync(dirname(this.file), { recursive: true });
    const devices = Object.fromEntries([...this.devices].map(([token, d]) => [token, { follow: d.follow, on: d.on, off: d.off, countries: d.countries, seen: d.seen }]));
    writeFileSync(`${this.file}.tmp`, JSON.stringify({ devices, sent: this.sent }), { mode: 0o600 });
    renameSync(`${this.file}.tmp`, this.file);
    this.dirty = false;
  }

  /** A device's choices, replacing what it sent before; false when there is no room for a new one. */
  subscribe(sub) {
    if (!this.devices.has(sub.token) && this.devices.size >= MAX_DEVICES) return false;
    const { token, ...choices } = sub;
    this.devices.set(token, { ...choices, seen: this.now() });
    this.dirty = true;
    this.save();
    return true;
  }

  /** Reminders off on that device: it is forgotten. */
  forget(token) {
    if (this.devices.delete(String(token ?? "").toLowerCase())) {
      this.dirty = true;
      this.save();
    }
  }

  /** The games and races to remind now, not yet reminded. */
  due(now = this.now()) {
    return this.events().filter((e) => {
      const state = e.status?.state;
      // A race weekend is under way before its race; a game, only once it kicks off.
      if (e.kind === "race" ? state === "final" : state !== "scheduled") return false;
      const left = startOf(e) - now;
      return left <= LEAD && left >= LAST && !this.sent[`${e.id}|${startOf(e)}`];
    });
  }

  /** One look at the clock: what is due goes, and the old is let go. */
  async tick() {
    if (this.running) return;
    this.running = true;
    try {
      const now = this.now();
      for (const e of this.due(now)) {
        this.sent[`${e.id}|${startOf(e)}`] = now;
        this.dirty = true;
        const to = [...this.devices].filter(([, d]) => wants(d, e));
        if (!to.length || !this.push) continue;
        let delivered = 0;
        for (let i = 0; i < to.length; i += WIDE) {
          await Promise.all(to.slice(i, i + WIDE).map(async ([token, d]) => {
            const out = await this.push.send(token, payload(e, d, { now, broadcastsFor: this.broadcastsFor }), { expiration: startOf(e), collapseId: e.id });
            if (out.status === 200) delivered++;
            else if (out.gone) this.devices.delete(token);
            else this.log(`reminders: ${e.id}: ${out.status} ${out.reason ?? ""}`);
          }));
        }
        this.log(`reminders: ${e.id} to ${delivered} of ${to.length} devices`);
      }
      for (const [mark, at] of Object.entries(this.sent)) {
        if (now - at > 86400e3) {
          delete this.sent[mark];
          this.dirty = true;
        }
      }
      for (const [token, d] of this.devices) {
        if (now - d.seen > FORGET) {
          this.devices.delete(token);
          this.dirty = true;
        }
      }
      this.save();
    } catch (err) {
      this.log(`reminders: ${err.message}`);
    } finally {
      this.running = false;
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
