import { test } from "node:test";
import assert from "node:assert/strict";
import { createCommand, DeviceRelay, MAX_DEVICE_OUTSTANDING, MAX_TITLE_SCALARS, validTitle } from "../src/commands.mjs";

const request = () => createCommand("create_reminder", { title: "راجع البيلد", minutes: 20 });
const socket = () => ({ frames: [], send(message) { this.frames.push(JSON.parse(message)); } });

test("validated Arabic reminder and five-second delivery window", () => {
  const c = request();
  assert.equal(c.title, "راجع البيلد");
  assert.equal(c.expiresAtMs - c.issuedAtMs, 5000);
});
test("rejects malformed titles, timing and unknown tools", () => {
  for (const input of [{title:"\n",minutes:1},{title:"a\nb",minutes:1},{title:"x",minutes:0},{title:"x",minutes:1000},{title:"x",minutes:"1"},{title:"x",minutes:1.2}]) {
    assert.throws(() => createCommand("create_reminder", input), TypeError);
  }
  assert.throws(() => createCommand("execute", {}), TypeError);
});
test("offline and expired requests are never queued", async () => {
  const relay = new DeviceRelay();
  const c = request();
  const mac = socket();
  assert.deepEqual(await relay.send(null, c), { status: "not_sent" });
  assert.deepEqual(await relay.send(mac, c, { now: () => c.expiresAtMs }), { status: "not_sent" });
  assert.equal(mac.frames.length, 0);
});
test("only matching save confirmation from the target socket succeeds", async () => {
  const relay = new DeviceRelay(), mac = socket(), other = socket(), c = request();
  const result = relay.send(mac, c);
  const ack = { version: 1, id: c.id, status: "saved", dueAtMs: c.issuedAtMs + 1200000 };
  assert.equal(mac.frames.length, 1);
  assert.equal(relay.receive(other, ack), false);
  assert.equal(relay.receive(mac, {...ack, id: request().id}), false);
  assert.equal(relay.receive(mac, {...ack, dueAtMs: Infinity}), false);
  assert.equal(relay.receive(mac, ack), true);
  assert.deepEqual(await result, { status: "saved", reminderId: c.id, dueAtMs: ack.dueAtMs });
  assert.equal(relay.receive(mac, ack), false);
});
test("disconnect after send is unconfirmed, not failed or saved", async () => {
  const relay = new DeviceRelay(), mac = socket();
  const result = relay.send(mac, request());
  relay.disconnected(mac);
  assert.deepEqual(await result, { status: "unconfirmed" });
});
test("timeout after send does not automatically retry", async () => {
  const relay = new DeviceRelay(), mac = socket(), c = request();
  let expire;
  const result = relay.send(mac, c, { timeout: cb => { expire = cb; }, cancel: () => {} });
  expire();
  assert.deepEqual(await result, { status: "unconfirmed" });
  assert.equal(mac.frames.length, 1);
});
test("list can never confirm a creation and doesn't expose extra fields", async () => {
  const relay = new DeviceRelay(), mac = socket(), c = createCommand("list_active_timers");
  const result = relay.send(mac, c);
  const ack = { version: 1, id: c.id, status: "listed", timers: [{title:"Timer",kind:"Reminder",dueAtMs:c.issuedAtMs,extra:"private"}] };
  assert.equal(relay.receive(mac, {...ack,status:"saved",dueAtMs:c.issuedAtMs}), false);
  assert.equal(relay.receive(mac, ack), true);
  assert.deepEqual(await result, {status:"listed",timers:[{title:"Timer",kind:"Reminder",dueAtMs:c.issuedAtMs}]});
});
test("bounds parallel traffic from one paired device", async () => {
  const relay = new DeviceRelay(), mac = socket();
  const pending = Array.from({length: MAX_DEVICE_OUTSTANDING}, () => relay.send(mac, request()));
  assert.deepEqual(await relay.send(mac, request()), {status:"busy"});
  relay.disconnected(mac);
  for (const result of await Promise.all(pending)) assert.deepEqual(result,{status:"unconfirmed"});
});
test("title limit counts Unicode scalars like the Mac app", () => {
  const emoji = "⏰".repeat(MAX_TITLE_SCALARS), arabic = "ر".repeat(MAX_TITLE_SCALARS);
  assert.ok(validTitle(emoji) && validTitle(arabic) && validTitle("  ok  "));
  assert.equal(createCommand("create_reminder", { title: "😀".repeat(MAX_TITLE_SCALARS), minutes: 1 }).title.length, MAX_TITLE_SCALARS * 2);
  for (const title of ["", "   ", "a\nb", "x".repeat(MAX_TITLE_SCALARS + 1), 7]) assert.equal(validTitle(title), false);
  assert.throws(() => createCommand("create_reminder", { title: "x".repeat(MAX_TITLE_SCALARS + 1), minutes: 1 }), TypeError);
});

test("an answer that comes too late is recognised, an unknown one is not", async () => {
  const relay = new DeviceRelay(), sent = [];
  const mac = { send: text => sent.push(JSON.parse(text)) };
  const command = createCommand("get_mac_status", {});
  assert.deepEqual(await relay.send(mac, command, { timeout: run => { queueMicrotask(run); return 1; }, cancel: () => {} }), { status: "unconfirmed" });
  assert.equal(relay.receive(mac, { version: 1, id: command.id, status: "online" }), false);
  assert.equal(relay.answersOld(command.id), true);
  assert.equal(relay.answersOld(command.id, Date.now() + 180_000), false);
  assert.equal(relay.answersOld(crypto.randomUUID()), false);
});
