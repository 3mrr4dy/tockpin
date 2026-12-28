import {test} from "node:test";
import assert from "node:assert/strict";
import {build} from "../../RemoteMCP/node_modules/esbuild/lib/main.js";
import {Miniflare} from "../../RemoteMCP/node_modules/miniflare/dist/src/index.js";
import {hash,signedApproval} from "../pairing.mjs";

const random = () => Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("hex");
const origin = "https://pilot-tockpin.test", callback = "https://chatgpt.com/connector_platform_oauth_redirect";
const json = (data, token, headers={}) => ({method:"POST",headers:{"Content-Type":"application/json",...(token ? {Authorization:"Bearer "+token}:{}),...headers},body:JSON.stringify(data)});
const form = (data,headers={}) => ({method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded",...headers},body:new URLSearchParams(data).toString()});
test("private hosted Worker: OAuth grant requires an independently approved Mac and can create, list and cancel a reminder", async () => {
  const bundle = await build({entryPoints:[new URL("../worker.mjs",import.meta.url).pathname],bundle:true,format:"esm",platform:"neutral",
    nodePaths:[new URL("../../RemoteMCP/node_modules",import.meta.url).pathname],mainFields:["module","main"],conditions:["workerd","worker"],
    external:["node:*","cloudflare:*"],write:false});
  const pilot = random();
  const runtime = new Miniflare({modules:true,script:bundle.outputFiles[0].text,compatibilityDate:"2026-08-05",
    compatibilityFlags:["nodejs_compat","global_fetch_strictly_public"],
    bindings:{PILOT_ORIGIN:origin,PILOT_CALLBACKS:callback,PILOT_INVITE:pilot},
    durableObjects:{ENROLLMENTS:{className:"HostedEnrollment",useSQLite:true}}});
  const fetch = (path,opts={}) => runtime.dispatchFetch(origin+path,{...opts,redirect:"manual"});
  try {
    const keys = await crypto.subtle.generateKey({name:"ECDSA",namedCurve:"P-256"},true,["sign","verify"]);
    const key = Buffer.from(await crypto.subtle.exportKey("raw",keys.publicKey)).toString("hex");
    const browserClaim=random(), poll=random();
    const pair = {key,claimHash:await hash(browserClaim),pollHash:await hash(poll)};
    assert.equal((await fetch("/pair/start",json(pair))).status,403);
    const start = await fetch("/pair/start",json(pair,pilot));
    assert.equal(start.status,200,await start.clone().text());
    const {id} = await start.json();
    const macPath = "/pair/"+id;
    assert.match(await (await fetch("/favicon.svg")).text(), /<svg/);
    assert.match(await (await fetch("/pair")).text(), /Opening ChatGPT/);
    assert.equal((await fetch("/pair/browser",json({id,claim:random()},null,{Origin:origin}))).status,403);
    const browser = await fetch("/pair/browser",json({id,claim:browserClaim},null,{Origin:origin}));
    const browserCookie = browser.headers.getSetCookie()[0].split(";")[0];
    const registration = await fetch("/oauth/register",json({redirect_uris:[callback],client_name:"Private pilot fixture",token_endpoint_auth_method:"none"}));
    assert.equal(registration.status,201,await registration.clone().text());
    const {client_id} = await registration.json();
    const verifier=random();
    const code_challenge=Buffer.from(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(verifier))).toString("base64url");
    const query = "?"+new URLSearchParams({client_id,redirect_uri:callback,response_type:"code",scope:"timers:cancel timers:create timers:read",
      resource:origin+"/mcp",code_challenge,code_challenge_method:"S256",state:"pilot-state"});
    assert.equal((await fetch("/authorize"+query)).status,403);
    const p = await fetch("/authorize"+query,{headers:{Cookie:browserCookie}});
    const html = await p.text();
    assert.equal(p.status,200,html);
    const handle = html.match(/name="handle" value="([^"]+)"/)[1];
    const cookie = [browserCookie,...p.headers.getSetCookie().map(value=>value.split(";")[0])].join("; ");
    const reload = () => fetch("/authorize"+query,{headers:{Cookie:cookie}});
    const restored = await reload();
    assert.equal(restored.status,200);
    assert.equal((await restored.text()).match(/name="handle" value="([^"]+)"/)[1],handle);
    assert.deepEqual(restored.headers.getSetCookie(),[]);
    const changed = new URLSearchParams(query);
    changed.set("state","unrelated-oauth-request");
    assert.equal((await fetch("/authorize?"+changed,{headers:{Cookie:cookie}})).status,403);
    const wait = (fields={handle,client:client_id},from=origin) =>
      fetch("/authorize/status",json(fields,null,{Origin:from,Cookie:cookie}));
    assert.match(html,/return to ChatGPT automatically/);
    assert.equal((await wait()).status,202);
    assert.equal((await wait({handle:"not-the-handle",client:client_id})).status,403);
    assert.equal((await wait({handle,client:client_id},"https://not-tockpin.test")).status,403);
    const finish = () => fetch("/authorize",form({handle,client:client_id},{Origin:origin,Cookie:cookie}));
    assert.equal((await finish()).status,409);
    const c = await fetch(macPath+"/poll",json({},poll));
    assert.equal(c.status,200,await c.clone().text());
    const {consent} = await c.json();
    assert.equal(consent.key,key);
    assert.deepEqual(consent.scopes,["timers:cancel","timers:create","timers:read"]);
    const proof = Buffer.from(await crypto.subtle.sign({name:"ECDSA",hash:"SHA-256"},keys.privateKey,signedApproval(consent))).toString("hex");
    const approved = await fetch(macPath+"/decision",json({approve:true,proof},poll));
    assert.equal(approved.status,200,await approved.clone().text());
    const {token:macToken} = await approved.json();
    assert.equal((await wait()).status,204);
    const afterApprovalReload = await reload();
    assert.equal(afterApprovalReload.status,200);
    assert.equal((await afterApprovalReload.text()).match(/name="handle" value="([^"]+)"/)[1],handle);
    assert.deepEqual(await (await fetch(macPath+"/state",json({},macToken))).json(),{assistantConnected:false});
    assert.equal((await fetch(macPath+"/state",json({},random()))).status,403);
    assert.equal((await fetch(macPath+"/decision",json({approve:true,proof},poll))).status,403);
    const f = await finish();
    assert.equal(f.status,303,await f.clone().text());
    assert.notEqual((await finish()).status,303,"original approval may only return one OAuth grant");
    const cb = new URL(f.headers.get("location"));
    assert.equal(cb.origin+cb.pathname,callback);
    assert.equal(cb.searchParams.get("state"),"pilot-state");
    const tokenParams={grant_type:"authorization_code",client_id,redirect_uri:callback,code:cb.searchParams.get("code"),resource:origin+"/mcp"};
    const t = await fetch("/oauth/token",form({...tokenParams,code_verifier:verifier}));
    assert.equal(t.status,200,await t.clone().text());
    const {access_token} = await t.json();
    const socket = await fetch(macPath+"/socket",{headers:{Upgrade:"websocket",Authorization:"Bearer "+macToken}});
    assert.equal(socket.status,101);
    socket.webSocket.accept();
    const title = "راجع Tockpin بعد ٤ دقايق";
    let timer;
    socket.webSocket.addEventListener("message",e=>{
      const command=JSON.parse(e.data);
      const send = (reply) => socket.webSocket.send(JSON.stringify({version:1,id:command.id,...reply}));
      if (command.type === "get_mac_status") return send({status:"online"});
      if (command.type === "list_active_timers") return send({status:"listed",timers:timer ? [timer] : []});
      if (command.type === "create_reminder") {
        assert.equal(command.title,title);
        timer={id:command.id,title,kind:"Reminder",dueAtMs:command.issuedAtMs+240000};
        return send({status:"saved",dueAtMs:timer.dueAtMs});
      }
      if (command.type === "cancel_reminder") {
        assert.equal(command.reminderId,timer.id);
        timer=undefined;
        return send({status:"cancelled",reminderId:command.reminderId});
      }
      assert.fail("Unexpected command");
    });
    const mcpHeaders={Authorization:"Bearer "+access_token,"Content-Type":"application/json",
      Accept:"application/json, text/event-stream","MCP-Protocol-Version":"2025-11-25"};
    const mcp = (method,params) => fetch("/mcp",{
      ...json({jsonrpc:"2.0",id:1,method,params}),headers:mcpHeaders
    });
    const result = async (method,params) => {
      const response=await mcp(method,params);
      const body=await response.text();
      assert.equal(response.status,200,body);
      const payload=JSON.parse(body.split("\n").find(line=>line.startsWith("data: "))?.slice(6) ?? body);
      assert.equal(payload.error,undefined,body);
      assert.equal(payload.result.isError!==true,true,body);
      return payload.result;
    };
    const call = async (name,args={}) => JSON.parse((await result("tools/call",{name,arguments:args})).content[0].text);
    assert.deepEqual((await result("tools/list",{})).tools.map(tool=>tool.name).sort(),
      ["cancel_reminder","create_reminder","get_mac_status","list_active_timers"]);
    assert.deepEqual(await call("get_mac_status"),{status:"online"});
    assert.deepEqual(await call("list_active_timers"),{status:"listed",timers:[]});
    const saved=await call("create_reminder",{title,minutes:4});
    assert.equal(saved.status,"saved");
    assert.deepEqual(await call("list_active_timers"),{status:"listed",timers:[{
      id:saved.reminderId,title,kind:"Reminder",dueAtMs:saved.dueAtMs
    }]});
    assert.deepEqual(await call("cancel_reminder",{reminderId:saved.reminderId}),
      {status:"cancelled",reminderId:saved.reminderId});
    assert.deepEqual(await call("list_active_timers"),{status:"listed",timers:[]});
    assert.deepEqual(await (await fetch(macPath+"/state",json({},macToken))).json(),{assistantConnected:true});
    assert.equal((await fetch(macPath+"/disconnect",json({},macToken))).status,200);
    assert.equal((await mcp("tools/list",{})).status,401);
  } finally { await runtime.dispose(); }
});

test("public hosted Worker: starts without an invite and names Claude in the Mac's consent", async () => {
  const bundle = await build({entryPoints:[new URL("../worker.mjs",import.meta.url).pathname],bundle:true,format:"esm",platform:"neutral",
    nodePaths:[new URL("../../RemoteMCP/node_modules",import.meta.url).pathname],mainFields:["module","main"],conditions:["workerd","worker"],
    external:["node:*","cloudflare:*"],write:false});
  const claude = "https://claude.ai/api/mcp/auth_callback", unknown = "https://assistant.example/callback";
  const runtime = new Miniflare({modules:true,script:bundle.outputFiles[0].text,compatibilityDate:"2026-08-05",
    compatibilityFlags:["nodejs_compat","global_fetch_strictly_public"],
    bindings:{PILOT_ORIGIN:origin,PILOT_CALLBACKS:[callback,claude,unknown].join(",")},
    durableObjects:{ENROLLMENTS:{className:"HostedEnrollment",useSQLite:true}}});
  const fetch = (path,opts={}) => runtime.dispatchFetch(origin+path,{...opts,redirect:"manual"});
  try {
    assert.deepEqual(await (await fetch("/health")).json(),{status:"ok",mode:"public"});
    const keys = await crypto.subtle.generateKey({name:"ECDSA",namedCurve:"P-256"},true,["sign","verify"]);
    const key = Buffer.from(await crypto.subtle.exportKey("raw",keys.publicKey)).toString("hex");
    const browserClaim=random(), poll=random();
    const start = await fetch("/pair/start",json({key,claimHash:await hash(browserClaim),pollHash:await hash(poll)}));
    assert.equal(start.status,200,await start.clone().text());
    const {id} = await start.json();
    const pairPage = await (await fetch("/pair?to=claude")).text();
    assert.match(pairPage,/Opening Claude/);
    assert.match(pairPage,/data-to="https:\/\/claude\.ai\/customize\/connectors\?modal=add-custom-connector&amp;connectorName=Tockpin&amp;connectorUrl=https%3A%2F%2Fpilot-tockpin\.test%2Fmcp"/);
    assert.doesNotMatch(pairPage,/<ol>|Copy link/);
    const browser = await fetch("/pair/browser",json({id,claim:browserClaim},null,{Origin:origin}));
    const browserCookie = browser.headers.getSetCookie()[0].split(";")[0];
    const registration = await fetch("/oauth/register",json({redirect_uris:[claude,unknown],client_name:"Claude fixture",token_endpoint_auth_method:"none"}));
    assert.equal(registration.status,201,await registration.clone().text());
    const {client_id} = await registration.json();
    const code_challenge=Buffer.from(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(random()))).toString("base64url");
    const query = redirect => "?"+new URLSearchParams({client_id,redirect_uri:redirect,response_type:"code",scope:"timers:create timers:read",
      resource:origin+"/mcp",code_challenge,code_challenge_method:"S256",state:"claude-state"});
    assert.equal((await fetch("/authorize"+query(unknown),{headers:{Cookie:browserCookie}})).status,403,
      "a callback outside the known assistants is refused even if configured");
    const page = await fetch("/authorize"+query(claude),{headers:{Cookie:browserCookie}});
    const html = await page.text();
    assert.equal(page.status,200,html);
    assert.match(html,/return to Claude automatically/);
    const {consent} = await (await fetch("/pair/"+id+"/poll",json({},poll))).json();
    assert.equal(consent.client,"Claude");
    assert.deepEqual(consent.scopes,["timers:create","timers:read"]);
  } finally { await runtime.dispose(); }
});
