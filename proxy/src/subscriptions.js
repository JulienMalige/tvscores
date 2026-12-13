import { teamKey } from "./teams.js";

/**
 * What a device asks of the kickoff reminders (`reminders.js`,
 * `PUT` and `PATCH /v1/reminders`): its push token, the keys of the teams it
 * follows (`teams.js`), the games it rang the bell on and those it
 * silenced, the countries whose channel a reminder names, and the few
 * competitions' names its language says otherwise. Cleaned here: anything
 * else is dropped.
 */

/** Subscriptions taken a minute: across every device, and from one address. */
export const SUBSCRIBES_PER_MIN = 600;
// A household's devices share an address, and each change sends every phone's.
export const SUBSCRIBES_PER_CLIENT = 60;
/** A phone's choices are a few hundred bytes; this holds two hundred teams. */
export const SUBSCRIPTION_BYTES = 16 * 1024;
const MAX_LIST = 200;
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
  // "Six Nations Championship" -> "Tournoi des Six Nations": the competitions the app names in its own words.
  const names = body.names && typeof body.names === "object" && !Array.isArray(body.names)
    ? Object.fromEntries(Object.entries(body.names).filter(([k, v]) => k.length <= 80 && typeof v === "string" && v.length && v.length <= 80).slice(0, 20))
    : {};
  return { token, follow: list(body.follow, KEY), on: list(body.on, KEY), off: list(body.off, KEY), countries: list(body.countries, COUNTRY, 10), names };
}

/** Whether this device wants a reminder for this game or race. */
export function wants(device, e) {
  if (device.off.includes(e.id)) return false;
  if (device.on.includes(e.id)) return true;
  if (e.kind === "race") return device.follow.some((key) => key.startsWith(`${e.sport}:`));
  return [e.home, e.away].some((side) => side && device.follow.includes(teamKey(e.sport, side.name)));
}
