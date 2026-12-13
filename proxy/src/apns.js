import { connect } from "node:http2";
import { createSign } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

/**
 * Apple's push service (APNs), for the kickoff reminders (reminders.js).
 *
 * One HTTP/2 connection, opened on the first push and kept while Apple keeps
 * it; a push is one request on it. Apple is told who we are by a token signed
 * with the team's push key (a `.p8` made on developer.apple.com), remade every
 * 50 minutes: Apple refuses one older than an hour, and one remade more often
 * than every 20.
 */

/** Production: the TestFlight and App Store builds' pushes go here; there is no development build. */
const APNS_ORIGIN = "https://api.push.apple.com";
/**
 * Who we are to Apple: the team (docs/release.md), the app the pushes are
 * for, and where the team's push key, `AuthKey_<KEY ID>.p8`, made by Julien
 * on developer.apple.com, is kept. Without the key nothing is sent.
 */
export const PUSH = {
  teamId: "BNZ6TK345E",
  topic: "com.julienmalige.tvscores",
  keyDir: process.env.TVSCORES_APNS_DIR || join(homedir(), ".config/tvscores/apns"),
};
const TOKEN_LIFE = 50 * 60e3;
const TIMEOUT = 10e3;

/**
 * The push key Julien uploaded: the one `AuthKey_<KEY ID>.p8` in `dir`
 * (`~/.config/tvscores/apns/`). Undefined when there is none yet; the
 * reminders then keep their subscriptions and send nothing.
 */
export function readPushKey(dir) {
  try {
    const name = readdirSync(dir).filter((f) => /^AuthKey_[A-Z0-9]{10}\.p8$/.test(f)).sort().at(-1);
    if (!name) return undefined;
    return { keyId: name.slice(8, 18), pem: readFileSync(join(dir, name), "utf8") };
  } catch {
    return undefined;
  }
}

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");

/** The ES256 token Apple reads in each push's `authorization` header. */
export function providerToken({ keyId, teamId, pem }, now = Date.now()) {
  const head = b64({ alg: "ES256", kid: keyId });
  const body = b64({ iss: teamId, iat: Math.floor(now / 1000) });
  const signer = createSign("SHA256");
  signer.update(`${head}.${body}`);
  return `${head}.${body}.${signer.sign({ key: pem, dsaEncoding: "ieee-p1363" }).toString("base64url")}`;
}

/**
 * `send(token, payload, { expiration, collapseId })` resolves to
 * `{ status, reason }`: 200 delivered to Apple; 410, or 400 with
 * `BadDeviceToken` or `DeviceTokenNotForTopic`, a device that is gone (`gone`
 * is true); anything else, a push that failed this once. Never rejects.
 */
export function apnsSender({ key, teamId, topic, origin = APNS_ORIGIN, log = () => {}, now = Date.now }) {
  let session;
  let bearer = { value: "", at: -Infinity };

  const authorization = () => {
    if (now() - bearer.at > TOKEN_LIFE) bearer = { value: providerToken({ ...key, teamId }, now()), at: now() };
    return `bearer ${bearer.value}`;
  };

  const open = () => {
    if (session && !session.closed && !session.destroyed) return session;
    const s = connect(origin);
    s.on("error", (err) => log(`apns: ${err.message}`));
    s.on("goaway", () => s.close());
    s.on("close", () => { if (session === s) session = undefined; });
    // An idle connection does not keep the proxy from stopping.
    s.unref?.();
    session = s;
    return s;
  };

  const send = (token, payload, { expiration, collapseId } = {}) => new Promise((resolve) => {
    // Signed before a connection is opened: a key that cannot sign leaves none behind.
    let signed;
    try {
      signed = authorization();
    } catch (err) {
      return resolve({ status: 0, reason: err.message });
    }
    let req;
    try {
      req = open().request({
        ":method": "POST",
        ":path": `/3/device/${token}`,
        authorization: signed,
        "apns-topic": topic,
        "apns-push-type": "alert",
        "apns-priority": "10",
        // Apple drops it once the game has started rather than deliver it late.
        ...(expiration ? { "apns-expiration": String(Math.floor(expiration / 1000)) } : {}),
        ...(collapseId ? { "apns-collapse-id": collapseId.slice(0, 64) } : {}),
        "content-type": "application/json",
      });
    } catch (err) {
      session = undefined;
      return resolve({ status: 0, reason: err.message });
    }
    let status = 0;
    let body = "";
    const done = (out) => {
      clearTimeout(timer);
      resolve(out);
    };
    const timer = setTimeout(() => {
      req.close();
      done({ status: 0, reason: "timeout" });
    }, TIMEOUT);
    req.setEncoding("utf8");
    req.on("response", (headers) => (status = headers[":status"]));
    req.on("data", (chunk) => (body += chunk));
    req.on("error", (err) => done({ status: 0, reason: err.message }));
    req.on("end", () => {
      let reason;
      try {
        reason = body ? JSON.parse(body).reason : undefined;
      } catch { /* Apple answers JSON; anything else is no reason */ }
      // A token Apple calls stale is remade for the next push.
      if (status === 403 && /ProviderToken/.test(reason ?? "")) bearer.at = -Infinity;
      const gone = status === 410 || (status === 400 && ["BadDeviceToken", "DeviceTokenNotForTopic"].includes(reason));
      done({ status, reason, gone });
    });
    req.end(JSON.stringify(payload));
  });

  return {
    send,
    close: () => session?.close(),
  };
}
