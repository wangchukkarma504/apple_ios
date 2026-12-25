// Tests relay/worker.js with stand-ins for Cloudflare and the phone: node --test tests/relay.test.mjs
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { beforeEach, test } from "node:test";

class Socket {
  readyState = 1;
  sent = [];
  onSend = () => {};
  send(text) {
    this.sent.push(text);
    this.onSend(JSON.parse(text));
  }
  close() {
    this.readyState = 3;
  }
}
globalThis.WebSocketRequestResponsePair = class {};
globalThis.WebSocketPair = class {
  0 = new Socket();
  1 = new Socket();
};
const RealResponse = globalThis.Response;
globalThis.Response = class extends RealResponse {
  constructor(body, init = {}) {
    super(body, init.status === 101 ? { status: 200 } : init); // Node can't make a 101 answer
    this.webSocket = init.webSocket;
  }
};

const { default: worker, Phone } = await import("../relay/worker.js");
const sha = (key) => createHash("sha256").update(key).digest("hex");

let env, phone, sockets, stored;
beforeEach(() => {
  sockets = [];
  stored = new Map();
  phone = new Phone({
    setWebSocketAutoResponse() {},
    acceptWebSocket: (socket) => sockets.push(socket),
    getWebSockets: () => sockets,
    storage: { get: async (key) => stored.get(key), put: async (key, value) => stored.set(key, value) },
  });
  phone.startMs = 100;
  phone.answerMs = 1000;
  const stub = { fetch: (input, init) => phone.fetch(input instanceof Request ? input : new Request(input, init)) };
  env = {
    CLAUDE_KEY_HASH: sha("claude"),
    PHONE_KEY_HASH: sha("phone"),
    PHONE: { idFromName: (name) => name, get: () => stub },
  };
});

const post = (body, key = "claude") =>
  worker.fetch(new Request("https://relay/mcp", { method: "POST", body, headers: { Authorization: `Bearer ${key}` } }), env);
const ask = async (method, params, id = 1) => (await post(JSON.stringify({ jsonrpc: "2.0", id, method, params }))).json();
const connect = (key = "phone") =>
  worker.fetch(new Request("https://relay/phone", { headers: { Authorization: `Bearer ${key}`, Upgrade: "websocket" } }), env);
const say = (value) => phone.webSocketMessage(sockets.at(-1), typeof value === "string" ? value : JSON.stringify(value));

test("accepts the right key however the form writes Bearer", async () => {
  const status = async (header) =>
    (await worker.fetch(new Request("https://relay/mcp", { method: "POST", body: '{"id":1,"method":"ping"}', headers: { Authorization: header } }), env)).status;
  for (const header of ["Bearer claude", "claude", "bearer Bearer claude", "  Bearer   claude "]) assert.equal(await status(header), 200, header);
  for (const header of ["Bearer", "Bearer ", "Basic claude", "Bearer claude2", "Bearer phone"]) assert.equal(await status(header), 401, header);
});

test("refuses wrong keys and other addresses", async () => {
  assert.equal((await post("{}", "phone")).status, 401);
  assert.equal((await post("{}", "")).status, 401);
  assert.equal((await connect("claude")).status, 401);
  assert.equal((await worker.fetch(new Request("https://relay/tools"), env)).status, 404);
  assert.equal((await worker.fetch(new Request("https://relay/call", { method: "POST" }), env)).status, 404);
  delete env.CLAUDE_KEY_HASH;
  assert.equal((await post("{}")).status, 401);
});

test("answers the start of a conversation by itself", async () => {
  assert.equal((await ask("initialize", { protocolVersion: "2025-06-18" })).result.protocolVersion, "2025-06-18");
  assert.equal((await post('{"jsonrpc":"2.0","method":"notifications/initialized"}')).status, 202);
  assert.deepEqual((await ask("tools/list")).result.tools, []);
  assert.equal((await ask("nope")).error.code, -32601);
  assert.equal((await post("not json")).status, 400);
  assert.equal((await post("null")).status, 400);
});

test("remembers the tools while the phone is away", async () => {
  await connect();
  await say({ type: "tools", tools: [{ name: "steps" }] });
  await say("not json");
  sockets = [];
  assert.deepEqual((await ask("tools/list")).result.tools, [{ name: "steps" }]);
  const { result } = await ask("tools/call", { name: "steps" });
  assert.equal(result.isError, true);
});

test("waits for an approval on the phone", async () => {
  await connect();
  sockets[0].onSend = async ({ id, message }) => {
    await say({ type: "started", id });
    const name = JSON.parse(message).params.name;
    const answer = { jsonrpc: "2.0", id: 1, result: { content: [{ type: "text", text: `歩数 ${name}` }] } };
    setTimeout(() => say({ type: "answer", id, answer }), 300); // longer than startMs
  };
  const answer = await ask("tools/call", { name: "steps" }, "abc");
  assert.equal(answer.id, "abc");
  assert.equal(answer.result.content[0].text, "歩数 steps");
  assert.equal(phone.waiting.size, 0);
});

test("gives up on a silent phone, and a new connection replaces the old one", async () => {
  await connect();
  assert.equal((await ask("tools/call", { name: "steps" })).result.isError, true);
  await connect();
  assert.equal(sockets[0].readyState, 3);
  assert.equal(sockets[1].readyState, 1);
});

test("lets Claude show photos in the chat", async () => {
  await connect();
  await say({ type: "tools", tools: [{ name: "view_photo" }, { name: "steps" }] });
  const [photo, steps] = (await ask("tools/list")).result.tools;
  const uri = photo._meta.ui.resourceUri;
  assert.equal(steps._meta, undefined);
  assert.equal((await ask("resources/list")).result.resources[0].uri, uri);
  const [page] = (await ask("resources/read", { uri })).result.contents;
  assert.equal(page.uri, uri);
  assert.equal(page.mimeType, "text/html;profile=mcp-app");
  assert.match(page.text, /^<!DOCTYPE html>/);
  assert.equal((await ask("resources/read", { uri: "ui://other" })).error.code, -32002);
});