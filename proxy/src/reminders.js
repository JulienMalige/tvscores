import { Devices } from "./devices.js";
import { wants } from "./subscriptions.js";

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
const TICK = 60e3;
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

export class Reminders extends Devices {
  /**
   * @param file where the devices and the reminders sent are kept (`devices.js`)
   * @param events the games and races kept by the schedulers, now
   * @param broadcastsFor a game's channels by country (`broadcasts.js`)
   * @param push `apns.js`'s sender, or nothing until the push key is in place
   */
  constructor({ file, events, broadcastsFor, push, now = Date.now, log = () => {}, maxDevices, maxBytes }) {
    super({ file, now, log, maxDevices, maxBytes });
    Object.assign(this, { events, broadcastsFor, push });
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
          this.confirm(token);
        } else if (out.gone) {
          this.goneFrom(token, now);
        } else {
          // Apple may have taken one it answered late: that one is not sent
          // twice. Any other is tried again the next minute, in the window.
          if (out.reason === "timeout") record.to.add(token);
          failed.add(`${out.status} ${out.reason ?? ""}`.trim());
        }
      }));
    }
    this.log(`reminders: ${e.id} to ${delivered} of ${to.length} devices${failed.size ? ` (${[...failed].join(", ")})` : ""}`);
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
