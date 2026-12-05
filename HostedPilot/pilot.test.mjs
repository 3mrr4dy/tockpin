import {test} from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {PilotPairing, hash, signedApproval, signedHeartbeat, signedDisconnect} from "./pairing.mjs";
import {LocalReceiptProbe} from "./receipts.mjs";

const origin = "https://hosted-tockpin.test";
const random = () => Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("hex");
const keygen = async () => {
  const keys = await crypto.subtle.generateKey({name:"ECDSA",namedCurve:"P-256"}, true, ["sign","verify"]);
  const key = Buffer.from(await crypto.subtle.exportKey("raw",keys.publicKey)).toString("hex");
  async function sign(bytes) {
    return Buffer.from(await crypto.subtle.sign({name:"ECDSA",hash:"SHA-256"},keys.privateKey,bytes)).toString("hex");
  }
  return {key,sign};
};
async function start(p, mac, scopes = ["timers:read","timers:create"]) {
  const verifier = random();
  return {verifier, consent:p.begin({client:"test OAuth client",scopes,verifierHash:await hash(verifier),key:mac.key})};
}
async function approval(keys, consent) {
  return {id:consent.id,key:keys.key,proof:await keys.sign(signedApproval(consent))};
}
async function pair(p, keys, scopes) {
  const {verifier,consent} = await start(p,keys,scopes);
  await p.approve(await approval(keys,consent));
  return p.redeem({id:consent.id,verifier});
}
test("approval precedes redemption and is single-use", async () => {
  const p = new PilotPairing(origin);
  const mac = await keygen();
  const {verifier,consent} = await start(p,mac);
  await assert.rejects(p.redeem({id:consent.id,verifier}), /approval_required/);
  const proof = await approval(mac,consent);
  const attempts = await Promise.allSettled([p.approve(proof),p.approve(proof)]);
  assert.equal(attempts.filter(x=>x.status==="fulfilled").length, 1);
  await assert.rejects(p.redeem({id:consent.id,verifier:random()}), /invalid_verifier/);
  const results = await Promise.allSettled([p.redeem({id:consent.id,verifier}),p.redeem({id:consent.id,verifier})]);
  assert.equal(results.filter(x=>x.status==="fulfilled").length,1);
});
test("a proof signs the exact request, relay and requested permissions", async () => {
  const p = new PilotPairing(origin);
  const mac = await keygen();
  const {consent} = await start(p,mac);
  for (const changed of [{scopes:["timers:cancel"]},{audience:"https://different.test"},{client:"different"}]) {
    const proof = await approval(mac,{...consent,...changed});
    await assert.rejects(p.approve(proof), /invalid_proof/);
  }
  const outsider = await keygen();
  await assert.rejects(p.approve(await approval(outsider,consent)), /invalid_proof/);
  assert.deepEqual(p.stats(),{paired:0,online:0});
});
test("expired requests cannot enroll a new device", async () => {
  let now = 1000;
  const p = new PilotPairing(origin,()=>now);
  const mac = await keygen();
  const {consent,verifier} = await start(p,mac);
  await p.approve(await approval(mac,consent));
  now = consent.expiresAt;
  await assert.rejects(p.redeem({id:consent.id,verifier}),/not_pending/);
  assert.deepEqual(p.stats(),{paired:0,online:0});
});
test("two installations cannot cross-read or cross-cancel with each other's grant", async () => {
  const p = new PilotPairing(origin);
  const a = await pair(p,await keygen(),["timers:read","timers:cancel"]);
  const b = await pair(p,await keygen(),["timers:read"]);
  assert.notEqual(a.device,b.device);
  assert.deepEqual(await p.authorize(a.token,a.device,"timers:cancel"),{device:a.device});
  for (const scope of ["timers:read","timers:cancel"]) await assert.rejects(p.authorize(a.token,b.device,scope), /unauthorized/);
  await assert.rejects(p.authorize(b.token,b.device,"timers:cancel"), /unauthorized/);
  await assert.rejects(p.authorize(random(),a.device,"timers:read"), /unauthorized/);
});
test("online uses unique verified devices and goes stale; extra grants don't inflate counts", async () => {
  let now = 1000;
  const p = new PilotPairing(origin,()=>now);
  const a = await keygen(), b = await keygen();
  const first = await pair(p,a), second = await pair(p,b);
  assert.equal((await pair(p,a)).device,first.device);
  assert.deepEqual(p.stats(),{paired:2,online:0});
  for (let i=0;i<2;i++) {
    const c = p.issueHeartbeat(first.device);
    await assert.rejects(p.heartbeat({...c,proof:await b.sign(signedHeartbeat(c))}), /invalid_heartbeat/);
    const v = {...c,proof:await a.sign(signedHeartbeat(c))};
    await assert.rejects(p.heartbeat({...v,device:second.device}), /invalid_heartbeat/);
    await p.heartbeat(v);
    await assert.rejects(p.heartbeat(v), /invalid_heartbeat/);
  }
  assert.deepEqual(p.stats(),{paired:2,online:1});
  now += 90_000;
  assert.deepEqual(p.stats(),{paired:2,online:0});
});
test("lost receipt then process restart replays the saved result once, without a second reminder", async () => {
  const dir = await mkdtemp(join(tmpdir(),"tockpin-pilot-receipts-"));
  const file = join(dir,"probe.sqlite");
  const create = {device:"A",operationID:crypto.randomUUID(),type:"create",title:"Test timer",minutes:4,issued:1000,deadline:6000};
  let db;
  try {
    db = new LocalReceiptProbe(file,"A");
    const original = db.apply(create,1100);
    assert.equal(original.status,"saved");
    db.close();
    db = new LocalReceiptProbe(file,"A");
    assert.deepEqual(db.apply(create,7000),original);
    assert.equal(db.list().length,1);
    assert.deepEqual(db.apply({...create,minutes:5},1200),{status:"conflict"});
    assert.deepEqual(db.apply({...create,operationID:crypto.randomUUID()},7000),{status:"expired"});
  } finally { db?.close(); await rm(dir,{recursive:true,force:true}); }
});
test("only the exact active reminder is cancelled", () => {
  const db = new LocalReceiptProbe(":memory:","A");
  try {
    const create = {device:"A",operationID:crypto.randomUUID(),type:"create",title:"Timer",minutes:1,issued:1000,deadline:6000};
    const a = db.apply(create,1100);
    const b = db.apply({...create,operationID:crypto.randomUUID()},1100);
    const cancel = {device:"A",operationID:crypto.randomUUID(),type:"cancel",reminderID:b.id,issued:1200,deadline:6200};
    assert.deepEqual(db.apply({...cancel,device:"B"},1300),{status:"rejected"});
    const saved = db.apply(cancel,1300);
    assert.deepEqual(saved,{status:"cancelled",id:b.id});
    assert.deepEqual(db.apply(cancel,1400),saved);
    assert.deepEqual(db.list().map(r=>r.id),[a.id]);
  } finally {db.close();}
});
test("disconnect needs separate device proof and revokes only its own grants", async () => {
  const p = new PilotPairing(origin);
  const ka = await keygen(), kb = await keygen();
  const a = await pair(p,ka), b = await pair(p,kb);
  const h = p.issueHeartbeat(a.device);
  await assert.rejects(p.disconnect({...h,proof:await ka.sign(signedDisconnect(h))}), /invalid_disconnect/);
  const d = p.issueDisconnect(a.device);
  await assert.rejects(p.disconnect({...d,proof:await kb.sign(signedDisconnect(d))}), /invalid_disconnect/);
  await p.disconnect({...d,proof:await ka.sign(signedDisconnect(d))});
  await assert.rejects(p.authorize(a.token,a.device,"timers:read"), /unauthorized/);
  assert.deepEqual(await p.authorize(b.token,b.device,"timers:read"),{device:b.device});
  assert.deepEqual(p.stats(),{paired:1,online:0});
});
