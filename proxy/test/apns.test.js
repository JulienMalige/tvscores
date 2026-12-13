import test from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http2";
import { generateKeyPairSync, createVerify } from "node:crypto";
import { apnsSender, providerToken } from "../src/apns.js";

const TOKEN = "ab".repeat(32);
const OTHER = "cd".repeat(32);
const T0 = Date.parse("2026-12-13T18:00:00Z");
const LATER = T0 + 15 * 60e3;

/** A stand-in for Apple: 200 for one device, 410 for the other; what it was sent, and how many connections. */
async function apple() {
  const seen = [];
  const server = createServer();
  let sessions = 0;
  server.on("session", () => sessions++);
  server.on("stream", (stream, headers) => {
    let body = "";
    stream.on("data", (c) => (body += c));
    stream.on("end", () => {
      seen.push({ headers, body: JSON.parse(body) });
      const gone = headers[":path"].endsWith(OTHER);
      stream.respond({ ":status": gone ? 410 : 200 });
      stream.end(gone ? JSON.stringify({ reason: "Unregistered" }) : "");
    });
  });
  await new Promise((done) => server.listen(0, "127.0.0.1", done));
  return {
    seen,
    sessions: () => sessions,
    origin: `http://127.0.0.1:${server.address().port}`,
    close: () => new Promise((done) => server.close(done)),
  };
}

test("Apple is sent a token signed with the push key, the app's topic, and the push", async () => {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const pem = privateKey.export({ type: "pkcs8", format: "pem" });
  const token = providerToken({ keyId: "ABCDE12345", teamId: "BNZ6TK345E", pem }, T0);
  const [head, claims, sig] = token.split(".");
  assert.deepEqual(JSON.parse(Buffer.from(head, "base64url")), { alg: "ES256", kid: "ABCDE12345" });
  assert.deepEqual(JSON.parse(Buffer.from(claims, "base64url")), { iss: "BNZ6TK345E", iat: T0 / 1000 });
  const verify = createVerify("SHA256");
  verify.update(`${head}.${claims}`);
  assert.ok(verify.verify({ key: publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(sig, "base64url")));

  const server = await apple();
  const { seen } = server;
  const push = apnsSender({ key: { keyId: "ABCDE12345", pem }, teamId: "BNZ6TK345E", topic: "com.julienmalige.tvscores", origin: server.origin });
  try {
    assert.deepEqual(await push.send(TOKEN, { aps: { alert: "x" } }, { expiration: LATER, collapseId: "football:tsdb:1" }), { status: 200, reason: undefined, gone: false });
    assert.deepEqual(await push.send(OTHER, { aps: { alert: "x" } }), { status: 410, reason: "Unregistered", gone: true });
    const h = seen[0].headers;
    assert.equal(h[":path"], `/3/device/${TOKEN}`);
    assert.match(h.authorization, /^bearer [\w-]+\.[\w-]+\.[\w-]+$/);
    assert.equal(h["apns-topic"], "com.julienmalige.tvscores");
    assert.equal(h["apns-push-type"], "alert");
    assert.equal(h["apns-expiration"], String((LATER) / 1000));
    assert.equal(h["apns-collapse-id"], "football:tsdb:1");
    assert.deepEqual(seen[0].body, { aps: { alert: "x" } });
  } finally {
    push.close();
    await server.close();
  }
});

test("a push key that cannot sign opens no connection to Apple", async () => {
  const server = await apple();
  const push = apnsSender({ key: { keyId: "ABCDE12345", pem: "a truncated file" },
    teamId: "BNZ6TK345E", topic: "com.julienmalige.tvscores", origin: server.origin });
  try {
    for (let i = 0; i < 3; i++) assert.equal((await push.send(TOKEN, { aps: { alert: "x" } })).status, 0);
    assert.equal(server.sessions(), 0);
  } finally {
    push.close();
    await server.close();
  }
});
