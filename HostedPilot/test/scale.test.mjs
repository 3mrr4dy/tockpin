import {test} from "node:test";
import assert from "node:assert/strict";
import * as s from "./service.mjs";
import {network} from "../network.mjs";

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
});

test("removing the connection in the assistant tells the Mac", async t => {
  const fetch = await s.service(t), link = await s.connect(fetch);
  const {closed} = await s.open(fetch,link);
  const revoked = await fetch("/oauth/token",s.form({token:link.tokens.refresh_token,client_id:link.client_id}));
  assert.equal(revoked.status,200,await revoked.clone().text());
  await closed;
  assert.equal((await fetch(link.path+"/socket",{headers:{Upgrade:"websocket",Authorization:"Bearer "+link.token}})).status,401);
});

test("a refresh keeps the connection, also when its answer was lost", async t => {
  const fetch = await s.service(t), link = await s.connect(fetch);
  const lost = await s.refresh(fetch,link);
  assert.equal(lost.status,200);
  const again = await s.refresh(fetch,link);
  assert.equal(again.status,200,"the previous refresh token still works until the new one is used");
  const {access_token} = await again.json();
  assert.equal((await s.mcp(fetch,access_token,"tools/list")).status,200);
  for (let i = 0; i < 20; i++) assert.equal((await s.refresh(fetch,link)).status,200);
  assert.equal((await fetch(link.path+"/state",s.json({},link.token))).status,200);
});

test("tools have titles, and an offline, refusing or silent Mac gives the assistant something to say", async t => {
  const fetch = await s.service(t), link = await s.connect(fetch);
  const {tools} = await s.result(await s.mcp(fetch,link.tokens.access_token,"tools/list"));
  assert.ok(tools.every(tool=>tool.title && typeof tool.annotations.readOnlyHint === "boolean"));
  const call = async (name,args={}) => s.result(await s.mcp(fetch,link.tokens.access_token,"tools/call",{name,arguments:args}));
  const offline = await call("create_reminder",{title:"Tea",minutes:4});
  assert.equal(offline.isError,true);
  assert.match(offline.content[0].text,/Nothing was sent.*not connected.*open Tockpin/);
  assert.equal((await call("get_mac_status")).content[0].text,'{"status":"offline"}');
  const {socket} = await s.open(fetch,link,command=>command.type === "cancel_reminder" ? {status:"rejected"} : undefined);
  assert.match((await call("cancel_reminder",{reminderId:crypto.randomUUID()})).content[0].text,/did not cancel anything/);
  assert.match((await call("create_reminder",{title:"Tea",minutes:4})).content[0].text,/may or may not have happened/);
  socket.close();
});

test("starts are limited per network and tool calls per connection", async t => {
  const fetch = await s.service(t,{ratelimits:{PAIR_LIMITER:{namespace_id:"1",simple:{limit:4,period:60}},CALL_LIMITER:{namespace_id:"2",simple:{limit:2,period:60}}}});
  const link = await s.connect(fetch), other = await s.connect(fetch);
  const call = async l => (await s.result(await s.mcp(fetch,l.tokens.access_token,"tools/call",{name:"get_mac_status",arguments:{}}))).content[0].text;
  const list = async l => (await s.result(await s.mcp(fetch,l.tokens.access_token,"tools/call",{name:"list_active_timers",arguments:{}}))).content[0].text;
  await call(link); await call(link);
  assert.match(await list(link),/too many requests/);
  assert.equal(await call(other),'{"status":"offline"}',"one busy connection doesn't slow another");
  const start = address => fetch("/pair/start",s.json({},null,{"CF-Connecting-IP":address}));
  for (let i = 0; i < 4; i++) assert.equal((await start("2001:db8:1:2::"+i)).status,400);
  const limited = await start("2001:db8:1:2:ffff::9");
  assert.equal(limited.status,429);
  assert.equal(limited.headers.get("Retry-After"),"60");
  assert.equal((await start("2001:db8:1:3::1")).status,400);
});

test("IPv6 addresses are counted by /64", () => {
  assert.equal(network("203.0.113.9"),"203.0.113.9");
  assert.equal(network("2001:DB8::1"),"2001:db8:0:0::/64");
  assert.equal(network("2001:0db8:0:0:1::"),"2001:db8:0:0::/64");
  assert.equal(network("::1"),"0:0:0:0::/64");
  assert.equal(network(null),"unknown");
});

test("a socket that keeps sending unexpected messages is closed", async t => {
  const fetch = await s.service(t), link = await s.connect(fetch);
  const {socket,closed} = await s.open(fetch,link);
  for (let i = 0; i < 30; i++) socket.send("{}");
  assert.equal((await closed).code,1008);
});

test("when storage can't be reached, people are told to wait and nobody is signed out", async t => {
  const fetch = await s.service(t,{durableObjects:{}});
  for (const path of ["/health","/pair/start"]) {
    const response = await fetch(path,path === "/health" ? {} : s.json({}));
    assert.equal(response.status,503);
    assert.equal(response.headers.get("Retry-After"),"60");
  }
  const id = s.random();
  const call = await s.mcp(fetch,[id,"g","t"].join(":"),"tools/list");
  assert.equal(call.status,503,"a 401 here would make the assistant drop a good connection");
});
