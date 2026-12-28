import {test} from "node:test";
import assert from "node:assert/strict";
import * as s from "./service.mjs";

test("registration stores nothing, repeats the same answer and drops other apps' callbacks", async t => {
  const fetch = await s.service(t);
  const register = uris => fetch("/oauth/register",s.json({redirect_uris:uris,client_name:"<b>x</b>",token_endpoint_auth_method:"client_secret_post"}));
  const first = await (await register([s.claude,"https://evil.example/cb"])).json();
  assert.deepEqual(first.redirect_uris,[s.claude]);
  assert.equal(first.token_endpoint_auth_method,"none");
  assert.equal(first.client_name,"Claude");
  assert.equal((await (await register([s.claude])).json()).client_id,first.client_id);
  for (const bad of [["https://evil.example/cb"],[],undefined,[7],["https://chatgpt.com/connector/oauth/a/../b"],["https://chatgpt.com/connector/oauth/"]]) {
    const refused = await register(bad);
    assert.equal(refused.status,400,String(bad));
    assert.equal((await refused.json()).error,"invalid_redirect_uri");
  }
  assert.equal((await fetch("/oauth/register",{method:"GET"})).status,405);
  const metadata = await (await fetch("/.well-known/oauth-authorization-server")).json();
  assert.deepEqual(metadata.token_endpoint_auth_methods_supported,["none"]);
  assert.equal(metadata.authorization_response_iss_parameter_supported,true);
  assert.ok(metadata.scopes_supported.includes("offline_access"));
  assert.equal((await fetch("/.well-known/oauth-authorization-server",{method:"HEAD"})).status,200);
  assert.equal((await fetch("/.well-known/oauth-authorization-server",{method:"OPTIONS",headers:{Origin:"https://claude.ai"}})).status,204);
  const resource = await (await fetch("/.well-known/oauth-protected-resource/mcp")).json();
  assert.deepEqual(resource.scopes_supported,["timers:cancel","timers:create","timers:read"]);
});

test("ChatGPT can use the callback it gives a single connector, and every answer names the issuer", async t => {
  const fetch = await s.service(t), own = "https://chatgpt.com/connector/oauth/Abc_123-x";
  const link = await s.connect(fetch,own);
  assert.equal(link.back.origin+link.back.pathname,own);
  assert.equal(link.back.searchParams.get("iss"),s.origin);
  assert.equal(link.consent.client,"ChatGPT");

  const mac = await s.begin(fetch), request = await s.authorize(fetch,mac,s.chatgpt);
  await s.decide(fetch,mac,false);
  const denied = new URL((await request.finish()).headers.get("location"));
  assert.equal(denied.searchParams.get("error"),"access_denied");
  assert.equal(denied.searchParams.get("iss"),s.origin);
  assert.equal(denied.searchParams.get("state"),"test-state");
});

test("one person's tokens never open another person's Mac", async t => {
  const fetch = await s.service(t), a = await s.connect(fetch), b = await s.connect(fetch);
  const [,grant,secret] = a.tokens.access_token.split(":");
  assert.equal((await s.mcp(fetch,[b.id,grant,secret].join(":"),"tools/list")).status,401);
  assert.equal((await fetch(b.path+"/socket",{headers:{Upgrade:"websocket",Authorization:"Bearer "+a.token}})).status,401);
  assert.equal((await fetch(b.path+"/disconnect",s.json({},a.token))).status,403);
  assert.equal((await s.mcp(fetch,b.tokens.access_token,"tools/list")).status,200);
});

test("disconnecting on the Mac ends the assistant's tokens at once, in a way it can recover from", async t => {
  const fetch = await s.service(t), link = await s.connect(fetch);
  const {closed} = await s.open(fetch,link);
  assert.equal((await fetch(link.path+"/disconnect",s.json({},link.token))).status,200);
  await closed;
  const refused = await s.mcp(fetch,link.tokens.access_token,"tools/list");
  assert.equal(refused.status,401);
  assert.match(refused.headers.get("WWW-Authenticate"),/resource_metadata="https:\/\/pilot-tockpin\.test\/\.well-known\/oauth-protected-resource\/mcp"/);
  const renewed = await s.refresh(fetch,link);
  assert.equal(renewed.status,400);
  assert.equal((await renewed.json()).error,"invalid_grant");
  assert.equal((await fetch(link.path+"/socket",{headers:{Upgrade:"websocket",Authorization:"Bearer "+link.token}})).status,401);
  assert.equal((await fetch(link.path+"/disconnect",s.json({},link.token))).status,200,"leaving twice is fine");
});

test("removing the connection in the assistant tells the Mac", async t => {
  const fetch = await s.service(t), link = await s.connect(fetch);
  const {closed} = await s.open(fetch,link);
  const revoked = await fetch("/oauth/token",s.form({token:link.tokens.refresh_token,client_id:link.client_id}));
  assert.equal(revoked.status,200,await revoked.clone().text());
  await closed;
  assert.equal((await fetch(link.path+"/socket",{headers:{Upgrade:"websocket",Authorization:"Bearer "+link.token}})).status,401);
});

test("a request that names no permission asks the Mac for the usual ones, and a narrower token stays narrow", async t => {
  const fetch = await s.service(t), mac = await s.begin(fetch);
  await s.authorize(fetch,mac,s.claude,"");
  assert.deepEqual((await s.decide(fetch,mac,true)).consent.scopes,["timers:cancel","timers:create","timers:read"]);
  const link = await s.connect(fetch);
  const narrow = await (await fetch("/oauth/token",s.form({grant_type:"refresh_token",client_id:link.client_id,
    refresh_token:link.tokens.refresh_token,resource:s.origin+"/mcp",scope:"timers:read"}))).json();
  const {tools} = await s.result(await s.mcp(fetch,narrow.access_token,"tools/list"));
  assert.deepEqual(tools.map(tool=>tool.name).sort(),["get_mac_status","list_active_timers"]);
});

test("a link from another site has to be confirmed before it ties this browser to a Mac", async t => {
  const fetch = await s.service(t);
  const own = await (await fetch("/pair?to=claude",{headers:{"Sec-Fetch-Site":"none"}})).text();
  assert.match(own,/Opening Claude/); assert.doesNotMatch(own,/data-ask/);
  const linked = await (await fetch("/pair?to=claude",{headers:{"Sec-Fetch-Site":"cross-site"}})).text();
  assert.match(linked,/data-ask="yes"/); assert.match(linked,/on your own Mac/);
});
