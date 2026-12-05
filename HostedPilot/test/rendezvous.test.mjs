import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { build } from "../../RemoteMCP/node_modules/esbuild/lib/main.js";
import { Miniflare } from "../../RemoteMCP/node_modules/miniflare/dist/src/index.js";
import { hash } from "../pairing.mjs";

const secret = () => Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("hex");
async function publicKey() {
  const {publicKey} = await crypto.subtle.generateKey({ name:"ECDSA", namedCurve:"P-256" }, true, ["sign","verify"]);
  return Buffer.from(await crypto.subtle.exportKey("raw", publicKey)).toString("hex");
}
test("hosted rendezvous state survives a local Worker restart; devices and OAuth clients remain distinct", async () => {
  const path = await mkdtemp(join(tmpdir(),"tockpin-rendezvous-"));
  const bundle = await build({entryPoints:[new URL("./rendezvous-fixture.mjs",import.meta.url).pathname],
    bundle:true,format:"esm",platform:"neutral",write:false});
  const make = () => new Miniflare({modules:true, script:bundle.outputFiles[0].text,
    compatibilityDate:"2026-08-05", durableObjectsPersist:path,
    durableObjects:{ENROLLMENTS:{className:"EnrollmentTestObject",useSQLite:true}}});
  const base = 10_000_000;
  let runtime = make();
  const run = async (room, method, input, now = base) => {
    const reply = await runtime.dispatchFetch("http://enroll.test/" + room, {
      method:"POST", headers:{"content-type":"application/json"}, body:JSON.stringify({method,input,now})
    });
    assert.equal(reply.status,200);
    return reply.json();
  };
  async function begin(room) {
    const key = await publicKey(), macPoll = secret(), browserClaim = secret();
    const row = {key, macPollHash:await hash(macPoll), browserClaimHash:await hash(browserClaim)};
    assert.deepEqual(await run(room,"start",row),{expiresAt:base+120_000});
    assert.equal(await run(room,"start",row),null);
    return {key,macPoll,browserClaim};
  }
  try {
    const a = await begin("mac-a"), b = await begin("mac-b");
    const handle = secret(), consentHandleHash = await hash(handle);
    const client = {validatedClientID:"client-a", consentHandleHash};
    assert.equal(await run("mac-a","poll",a.macPoll),null);
    assert.equal(await run("mac-b","bindBrowser",{...client,browserClaim:a.browserClaim}),false);
    const bind = { ...client,browserClaim:a.browserClaim };
    const outcomes = await Promise.all([run("mac-a","bindBrowser",bind),run("mac-a","bindBrowser",bind)]);
    assert.equal(outcomes.filter(Boolean).length,1);
    await runtime.dispose();
    runtime = make();
    assert.equal(await run("mac-a","poll",b.macPoll),null);
    assert.equal(await run("mac-a","poll",a.browserClaim),null);
    const poll = await run("mac-a","poll",a.macPoll);
    assert.deepEqual(poll,{key:a.key,clientID:"client-a",consentHandleHash,expiresAt:base+120_000});
    const approval = {key:a.key,clientID:"client-a",consentHandle:handle};
    assert.equal(await run("mac-a","consumeApproved",{...approval,key:b.key}),false);
    assert.equal(await run("mac-a","consumeApproved",{...approval,clientID:"client-b"}),false);
    assert.equal(await run("mac-a","consumeApproved",approval),true);
    assert.equal(await run("mac-a","consumeApproved",approval),false);
    assert.equal(await run("mac-a","poll",a.macPoll),null);
    assert.equal(await run("mac-b","bindBrowser",{...client,browserClaim:b.browserClaim},base+120_000),false);
  } finally {
    await runtime.dispose();
    await rm(path,{recursive:true,force:true});
  }
});
