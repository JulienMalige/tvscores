import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { parseSubscription } from "./subscriptions.js";

/**
 * The devices that take kickoff reminders (`reminders.js`), and who has had
 * which reminder, kept in one file that only the proxy reads (mode 600).
 *
 * A phone's own `PUT` replaces what it sent before, and counts over Apple
 * having once called its token gone: the app is there, and asks. Another of
 * the viewer's devices (`PATCH`) may only update a phone that subscribed
 * itself and that Apple has not called gone. When the book is full, the
 * device heard from longest ago that never had a reminder delivered makes
 * room, so strangers filling it push out one another, not the phones in use.
 */

/** A device not heard from in this long is forgotten. */
export const FORGET = 180 * 86400e3;
/** Another device's word for a token Apple called gone is refused this long. */
const GONE = 30 * 86400e3;
/** Past this many devices, or this much written, one makes room. */
export const MAX_DEVICES = 50_000;
export const MAX_BYTES = 32 * 1024 * 1024;
/** A device's change waits this long to reach the disk, with the others made meanwhile. */
const SAVE_AFTER = 5e3;

export class Devices {
  constructor({ file, now = Date.now, log = () => {}, maxDevices = MAX_DEVICES, maxBytes = MAX_BYTES }) {
    Object.assign(this, { file, now, log, maxDevices, maxBytes });
    /** token -> { follow, on, off, countries, names, seen, confirmed, size }, the one heard from longest ago first */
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
    let raw;
    try {
      raw = JSON.parse(readFileSync(this.file, "utf8"));
    } catch {
      return; // none yet
    }
    for (const [token, d] of Object.entries(raw.devices ?? {})) {
      const clean = parseSubscription({ ...d, token });
      if (clean) this.keep(clean, Number(d.seen) || this.now(), d.confirmed === true);
    }
    for (const [mark, r] of Object.entries(raw.sent ?? {})) {
      const at = typeof r === "number" ? r : r?.at;
      if (Number.isFinite(at)) this.sent.set(mark, { at, to: new Set(Array.isArray(r?.to) ? r.to : []) });
    }
    for (const [token, at] of Object.entries(raw.gone ?? {})) if (Number.isFinite(at)) this.gone.set(token, at);
  }

  /** Written now, if anything changed; a disk that refuses is logged, never fatal. */
  save() {
    clearTimeout(this.saveTimer);
    this.saveTimer = undefined;
    if (!this.dirty) return;
    try {
      mkdirSync(dirname(this.file), { recursive: true });
      const devices = Object.fromEntries([...this.devices].map(([token, { size, ...d }]) => [token, d]));
      const sent = Object.fromEntries([...this.sent].map(([mark, r]) => [mark, { at: r.at, to: [...r.to] }]));
      writeFileSync(`${this.file}.tmp`, JSON.stringify({ devices, sent, gone: Object.fromEntries(this.gone) }), { mode: 0o600 });
      renameSync(`${this.file}.tmp`, this.file);
      this.dirty = false;
    } catch (err) {
      this.log(`reminders: not saved, ${err.message}`);
    }
  }

  saveSoon() {
    this.dirty = true;
    if (this.saveTimer) return;
    this.saveTimer = setTimeout(() => this.save(), SAVE_AFTER);
    this.saveTimer.unref?.();
  }

  /** A device's choices, last in the list as the one heard from last. */
  keep({ token, ...choices }, seen, confirmed = this.devices.get(token)?.confirmed ?? false) {
    this.drop(token);
    const size = token.length + JSON.stringify(choices).length;
    while (this.devices.size && (this.devices.size >= this.maxDevices || this.bytes + size > this.maxBytes)) {
      this.drop(this.roomMaker());
    }
    this.devices.set(token, { ...choices, seen, confirmed, size });
    this.bytes += size;
  }

  /** The device heard from longest ago that never had a reminder delivered; failing that, the one heard from longest ago. */
  roomMaker() {
    for (const [token, d] of this.devices) if (!d.confirmed) return token;
    return this.devices.keys().next().value;
  }

  drop(token) {
    const d = this.devices.get(token);
    if (!d) return;
    this.devices.delete(token);
    this.bytes -= d.size;
  }

  /**
   * A device's choices, replacing what it sent before: "ok". From another
   * of the viewer's devices (`known`): "unknown" for a phone that did not
   * subscribe itself, so one that turned reminders off stays off, and
   * "gone" for one Apple called gone.
   */
  subscribe(sub, { known = false } = {}) {
    if (known) {
      if (this.gone.has(sub.token)) return "gone";
      if (!this.devices.has(sub.token)) return "unknown";
    } else if (this.gone.delete(sub.token)) {
      this.dirty = true;
    }
    this.keep(sub, this.now());
    this.saveSoon();
    return "ok";
  }

  /** Reminders off on that device: forgotten, and written before the phone is told. */
  forget(token) {
    const t = String(token ?? "").toLowerCase();
    if (!this.devices.has(t)) return;
    this.drop(t);
    this.dirty = true;
    this.save();
  }

  /** Apple delivered it a reminder: a phone in use, which strangers do not push out. */
  confirm(token) {
    const d = this.devices.get(token);
    if (!d || d.confirmed) return;
    d.confirmed = true;
    this.dirty = true;
  }

  /** Apple says the app has left that device. */
  goneFrom(token, now) {
    this.drop(token);
    this.gone.set(token, now);
    this.dirty = true;
  }

  /** Reminders a day old, Apple's word a month old, and devices silent for six months, let go. */
  prune(now) {
    const old = (map, age, at) => {
      for (const [key, value] of map) {
        if (now - at(value) > age) {
          map.delete(key);
          this.dirty = true;
        }
      }
    };
    old(this.sent, 86400e3, (r) => r.at);
    old(this.gone, GONE, (at) => at);
    for (const [token, d] of this.devices) {
      if (now - d.seen > FORGET) {
        this.drop(token);
        this.dirty = true;
      }
    }
  }
}
