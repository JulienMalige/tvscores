import { send } from "./respond.js";

/**
 * What the endpoints a device writes to share (`/v1/diag`, `/v1/reminders`):
 * open to anyone who can reach us, so each is rationed and reads a body of
 * bounded size.
 */

/** A gate that lets `max` requests a minute through, across every device. */
export function rationed(max, now = Date.now) {
  let window = { at: 0, count: 0 };
  return () => {
    if (now() - window.at > 60e3) window = { at: now(), count: 0 };
    return ++window.count <= max;
  };
}

/** A request's JSON body, up to `max` bytes, to `use`; a 400 when it is not JSON, a 500 when `use` throws. */
export function readJson(req, res, max, use, log = () => {}) {
  let raw = "";
  req.on("data", (chunk) => {
    raw += chunk;
    if (raw.length > max) req.destroy();
  });
  req.on("error", () => {});
  req.on("end", () => {
    try {
      let body;
      try {
        body = JSON.parse(raw);
      } catch {
        return send(res, 400, { error: "json body required" });
      }
      use(body);
    } catch (err) {
      log(`${req.method} ${String(req.url).slice(0, 120)} failed: ${err.message}`);
      if (!res.headersSent) send(res, 500, { error: "not kept" });
    }
  });
}
