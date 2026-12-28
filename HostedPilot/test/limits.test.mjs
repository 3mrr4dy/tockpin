import {test} from "node:test";
import assert from "node:assert/strict";
import * as s from "./service.mjs";
import {network} from "../network.mjs";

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
  const [created,listed,status] = await Promise.all([call("create_reminder",{title:"Tea",minutes:4}),call("list_active_timers"),call("get_mac_status")]);
  assert.match(created.content[0].text,/may or may not have happened/);
  assert.match(listed.content[0].text,/Nothing was changed.*try once more/);
  assert.match(JSON.parse(status.content[0].text).reason,/did not answer in time/);
  socket.close();
});

test("oversized and too frequent token requests are turned away without ending the connection", async t => {
  const fetch = await s.service(t,{ratelimits:{CALL_LIMITER:{namespace_id:"2",simple:{limit:2,period:60}}}});
  const link = await s.connect(fetch);
  assert.equal((await fetch("/oauth/token",s.form({grant_type:"refresh_token",refresh_token:"x".repeat(20_000)}))).status,413);
  assert.equal((await s.refresh(fetch,link)).status,200);
  assert.equal((await s.refresh(fetch,link)).status,200);
  const limited = await s.refresh(fetch,link);
  assert.equal(limited.status,429);
  assert.equal((await limited.json()).error,"temporarily_unavailable");
  assert.equal((await fetch(link.path+"/state",s.json({},link.token))).status,200);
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
  const limited = await start("2001:db8:1:ff:ffff::9");
  assert.equal(limited.status,429);
  assert.equal(limited.headers.get("Retry-After"),"60");
  assert.equal((await start("2001:db8:1:100::1")).status,400);
});

test("IPv6 addresses are counted by /56", () => {
  assert.equal(network("203.0.113.9"),"203.0.113.9");
  assert.equal(network("2001:DB8::1"),"2001:db8:0:0::/56");
  assert.equal(network("2001:0db8:0:0:1::"),"2001:db8:0:0::/56");
  assert.equal(network("::1"),"0:0:0:0::/56");
  assert.equal(network("2001:db8:1:2ff:9::1"),"2001:db8:1:200::/56");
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
