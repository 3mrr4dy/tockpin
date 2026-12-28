import {test} from "node:test";
import assert from "node:assert/strict";
import {ConnectionEnded,OAuthStore} from "../oauth-store.mjs";

const id = "a".repeat(64), grant = "grant:"+id+":g", token = "token:"+id+":g:t";
function store(answer=true,options={exchange:true}) {
  const saved = [];
  const room = () => ({oauthPut:async entries=>{ if (answer instanceof Error) throw answer; if (answer) saved.push(entries.map(e=>e.key)); return answer; }});
  return {saved,records:new OAuthStore({},room,options)};
}

test("a token exchange saves its grant and token together or not at all", async () => {
  const works = store();
  await works.records.put(grant,"{}",{expirationTtl:60});
  assert.deepEqual(works.saved,[],"the used code isn't recorded before its token exists");
  await works.records.put(token,"{}",{expirationTtl:60});
  await works.records.flush();
  assert.deepEqual(works.saved,[[grant,token]]);
  const fails = store(new Error("storage"));
  await fails.records.put(grant,"{}",{expirationTtl:60});
  await assert.rejects(fails.records.put(token,"{}",{expirationTtl:60}),/storage/);
  assert.deepEqual(fails.saved,[]);
});

test("outside an exchange a grant is saved at once, and an ended connection refuses it", async () => {
  const works = store(true,{});
  await works.records.put(grant,"{}",{expiration:Math.floor(Date.now()/1000)+60});
  assert.deepEqual(works.saved,[[grant]]);
  await assert.rejects(store(false,{}).records.put(grant,"{}",{expirationTtl:60}),ConnectionEnded);
  await assert.rejects(works.records.put("grant:someone:g","{}",{expirationTtl:60}),ConnectionEnded);
});
