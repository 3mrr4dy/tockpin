// The enrollment object on its own, with a clock the test controls and storage that counts written rows.
import {test,mock} from "node:test";
import assert from "node:assert/strict";
import {writeFile,mkdtemp,rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {bundle,random} from "./service.mjs";
import {hash,signedApproval} from "../pairing.mjs";

const dir = await mkdtemp(join(tmpdir(),"tockpin-room-"));
await writeFile(join(dir,"cloudflare.mjs"),"export class DurableObject { constructor(ctx,env) { this.ctx = ctx; this.env = env; } }");
await writeFile(join(dir,"room.mjs"),await bundle("../hosted-room.mjs",{external:["node:*"],alias:{"cloudflare:workers":join(dir,"cloudflare.mjs")}}));
const {HostedEnrollment} = await import(join(dir,"room.mjs"));
test.after(()=>rm(dir,{recursive:true}));
mock.method(console,"log",()=>{});

const MINUTE = 60_000, DAY = 86_400_000;
class Storage {
  data = new Map(); alarm = null; rows = 0;
  async get(key) { return structuredClone(this.data.get(key)); }
  async put(key,value) { this.rows++; this.data.set(key,structuredClone(value)); }
  async delete(key) { this.rows++; return this.data.delete(key); }
  async deleteAll() { this.rows += this.data.size; this.data.clear(); }
  async setAlarm(at) { this.rows++; this.alarm = at; }
  async deleteAlarm() { this.alarm = null; }
  async transaction(run) { return run(this); }
}
function room() {
  const storage = new Storage(), sockets = [];
  const object = new HostedEnrollment({storage,getWebSockets:()=>sockets},{});
  const post = (path,data) => object.fetch(new Request("https://room"+path,{method:"POST",body:JSON.stringify(data)}));
  // Runs every alarm that is due by then, as the platform would.
  const pass = async ms => {
    const end = Date.now() + ms;
    while (storage.alarm !== null && storage.alarm <= end) {
      mock.timers.setTime(storage.alarm); storage.alarm = null; await object.alarm();
    }
    mock.timers.setTime(end);
  };
  return {object,storage,sockets,post,pass};
}
async function start(r) {
  const keys = await crypto.subtle.generateKey({name:"ECDSA",namedCurve:"P-256"},true,["sign","verify"]);
  const key = Buffer.from(await crypto.subtle.exportKey("raw",keys.publicKey)).toString("hex"), claim = random(), poll = random();
  assert.equal((await r.post("/start",{key,claimHash:await hash(claim),pollHash:await hash(poll)})).status,200);
  return {keys,claim,poll};
}
async function link(r) {
  const {keys,claim,poll} = await start(r), handle = "consent-handle", handleHash = await hash(handle);
  assert.equal(await put(r,"transaction:x",Date.now()+10*MINUTE),true);
  assert.equal((await r.post("/attach",{id:random(),claim,handle,handleHash,requestHash:random(),oauthClientID:"c",client:"Claude",scopes:["timers:read"],audience:"a"})).status,200);
  const {consent} = await (await r.post("/poll",{poll})).json();
  const proof = Buffer.from(await crypto.subtle.sign({name:"ECDSA",hash:"SHA-256"},keys.privateKey,signedApproval(consent))).toString("hex");
  const {token} = await (await r.post("/decision",{poll,approve:true,proof})).json();
  assert.equal((await r.post("/finish",{handleHash,oauthClientID:"c"})).status,200);
  await r.object.oauthDelete("transaction:x");
  return {token};
}
const put = (r,key,expiresAt) => r.object.oauthPut([{key,value:"{}",expiresAt}]);
const grant = (r,life) => put(r,"grant:u:g",Date.now()+life);
const empty = r => r.storage.data.size === 0 && r.storage.alarm === null;
const clock = t => { mock.timers.enable({apis:["Date"],now:1_800_000_000_000}); t.after(()=>mock.timers.reset()); };

test("a request nobody finishes leaves nothing behind", async t => {
  clock(t); const r = room();
  await start(r);
  await r.pass(10*MINUTE);
  assert.ok(empty(r));
});

test("an alarm that comes early waits instead of forgetting to clean up", async t => {
  clock(t); const r = room();
  await start(r);
  mock.timers.setTime(Date.now()+9*MINUTE); r.storage.alarm = null;
  await r.object.alarm();
  assert.equal(r.storage.data.size,1);
  await r.pass(2*MINUTE);
  assert.ok(empty(r));
});

test("an approval that the browser never completes ends, and closes the Mac's socket", async t => {
  clock(t); const r = room();
  await link(r);
  let closed = false;
  r.sockets.push({close(){ closed = true; }});
  await r.pass(11*MINUTE);
  assert.ok(empty(r)); assert.ok(closed);
});

test("a used connection stays, and one unused for 90 days ends", async t => {
  clock(t); const r = room();
  const {token} = await link(r);
  await grant(r,90*DAY);
  for (let i = 0; i < 10; i++) { await r.pass(60*DAY); assert.equal(await grant(r,90*DAY),true); }
  assert.equal((await r.post("/state",{token})).status,200);
  await r.pass(89*DAY);
  assert.equal((await r.post("/state",{token})).status,200);
  await r.pass(2*DAY);
  assert.ok(empty(r));
});

test("records are refused without an open connection or an end date, and old tokens don't pile up", async t => {
  clock(t); const r = room();
  assert.equal(await grant(r,DAY),false);
  assert.equal(r.storage.data.size,0,"a made-up ID can't create storage");
  await start(r);
  assert.equal(await grant(r,DAY),false,"no grant before the Mac approves");
  const linked = room();
  await link(linked);
  assert.equal(await put(linked,"grant:u:g",undefined),false);
  await grant(linked,90*DAY);
  for (let i = 0; i < 40; i++) await put(linked,"token:u:g:"+i,Date.now()+60*MINUTE+i);
  const names = (await linked.object.oauthList("")).map(k=>k.name);
  assert.equal(names.length,13);
  assert.ok(names.includes("grant:u:g") && names.includes("token:u:g:39"));
  await linked.pass(2*60*MINUTE);
  assert.deepEqual((await linked.object.oauthList("token:")),[]);
});

test("rows written stay within what the capacity figures in the README assume", async t => {
  clock(t);
  const unfinished = room();
  await start(unfinished); await unfinished.pass(10*MINUTE);
  assert.ok(unfinished.storage.rows <= 3,"unfinished request: "+unfinished.storage.rows);
  const r = room();
  await link(r);
  await grant(r,10*MINUTE); await grant(r,90*DAY);
  await put(r,"token:u:g:1",Date.now()+60*MINUTE);
  await r.object.oauthGet("token:u:g:1",true);
  await r.pass(12*MINUTE);
  assert.ok(r.storage.rows <= 16,"new connection: "+r.storage.rows);
  const before = r.storage.rows;
  await r.object.oauthPut([{key:"grant:u:g",value:"{}",expiresAt:Date.now()+90*DAY},{key:"token:u:g:2",value:"{}",expiresAt:Date.now()+60*MINUTE}]);
  assert.equal(r.storage.rows-before,1,"refresh");
  await r.object.oauthGet("token:u:g:2",true);
  assert.equal(r.storage.rows-before,1,"a tool call writes nothing");
});
