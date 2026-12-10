import { test } from "node:test";
import assert from "node:assert/strict";
import { Miniflare } from "miniflare";
import { build } from "esbuild";
import { randomSecret } from "../src/pairing.mjs";

test("OAuth, pair-once, and MCP delivery through a real Cloudflare-compatible runtime", async () => {
  const setup = randomSecret(), origin = "https://tockpin.test";
  const bundle = await build({entryPoints:["src/index.mjs"],bundle:true, format:"esm", platform:"neutral",
    mainFields:["module","main"],conditions:["workerd","worker"],external:["cloudflare:*","node:*"],write:false});
  const mf = new Miniflare({modules:true, script:bundle.outputFiles[0].text, compatibilityDate:"2026-08-05",
    compatibilityFlags:["nodejs_compat","global_fetch_strictly_public"], bindings:{SETUP_SECRET:setup}, kvNamespaces:["OAUTH_KV"],
    durableObjects:{DEVICE_ROOM:{className:"DeviceRoom",useSQLite:true}}});
  const send = (path, init) => mf.dispatchFetch(origin + path, { redirect:"manual",...init });
  const json = (data) => ({method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(data)});
  const form = (data, headers = {}) => ({ method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded",Origin:origin,...headers},
    body:new URLSearchParams(data).toString() });
  try {
    assert.equal((await send("/mcp", json({}))).status,401);
    const setupPage = await send("/setup");
    assert.equal(setupPage.headers.get("Referrer-Policy"),"same-origin");
    assert.match(setupPage.headers.get("Content-Security-Policy"),/form-action 'self';/);
    assert.equal((await send("/setup",form({action:"pair",secret:setup},{Origin:"null"}))).status,403);
    assert.equal((await send("/setup",form({action:"pair",secret:randomSecret()}))).status,403);
    const pairing = await send("/setup",form({action:"pair",secret:setup}));
    assert.equal(pairing.status,200);
    const code = (await pairing.text()).match(/code=([a-f0-9]{64})/)?.[1];
    assert.ok(code);
    const mac = await send("/device/exchange",json({code}));
    assert.equal(mac.status,200);
    const {token:deviceToken} = await mac.json();
    assert.equal((await send("/device/exchange",json({code}))).status,401);
    assert.equal((await send("/device/pair", {method:"POST", headers:{Authorization:`Bearer ${randomSecret()}`}})).status,401);
    const direct = await send("/device/pair", {method:"POST", headers:{Authorization:`Bearer ${setup}`}});
    assert.equal(direct.status,200);
    assert.equal(direct.headers.get("Cache-Control"),"no-store");
    const {token:freshToken} = await direct.json();
    assert.notEqual(freshToken, deviceToken);
    assert.equal((await send("/device/socket",{headers:{Upgrade:"websocket",Authorization:`Bearer ${deviceToken}`}})).status,401);
    const wsHeaders = {Upgrade:"websocket",Authorization:`Bearer ${freshToken}`};
    assert.equal((await send("/device/socket",{headers:{Upgrade:"websocket"}})).status,401);
    const linked = await send("/device/socket",{headers:wsHeaders});
    assert.equal(linked.status,101);
    const socket = linked.webSocket;
    socket.accept();
    let reminderId;
    socket.addEventListener("message", event => {
      const cmd = JSON.parse(event.data);
      const ack = {version:1,id:cmd.id};
      if (cmd.type === "get_mac_status") ack.status = "online";
      else if (cmd.type === "cancel_reminder") {
        assert.equal(cmd.reminderId, reminderId);
        Object.assign(ack, {status:"cancelled", reminderId});
      } else {
        assert.equal(cmd.title,"راجع البيلد");
        reminderId = cmd.id;
        Object.assign(ack, {status:"saved",dueAtMs:cmd.issuedAtMs + cmd.minutes * 60000});
      }
      socket.send(JSON.stringify(ack));
    });

    const cb = "https://chatgpt.com/connector_platform_oauth_redirect";
    const registration = await send("/oauth/register",json({redirect_uris:[cb],client_name:"Test assistant",token_endpoint_auth_method:"none"}));
    assert.ok(registration.ok, await registration.clone().text());
    const {client_id} = await registration.json();
    const verifier = randomSecret();
    const challenge = Buffer.from(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier))).toString("base64url");
    const authQuery = "/authorize?" + new URLSearchParams({client_id,redirect_uri:cb,response_type:"code",
      scope:"timers:create timers:read timers:cancel",resource:origin + "/mcp",code_challenge:challenge,code_challenge_method:"S256",state:"test-state"});
    const auth = await send(authQuery);
    const html = await auth.text();
    assert.equal(auth.status,200,html);
    assert.equal(auth.headers.get("Referrer-Policy"),"same-origin");
    assert.match(auth.headers.get("Content-Security-Policy"), /form-action 'self' https:\/\/chatgpt\.com;/);
    const handle = html.match(/name="handle" value="([^"]+)"/)?.[1];
    assert.ok(handle);
    assert.match(html,/name="secret"/);
    assert.match(html,/Start reminders/);
    assert.doesNotMatch(html,/connector_platform_oauth_redirect/);
    const cookie = auth.headers.get("Set-Cookie").split(";")[0];
    const allowedForm = form({handle,choice:"approve",secret:setup,scope:"timers:create"},{Cookie:cookie});
    allowedForm.body += "&scope=timers%3Aread";
    allowedForm.body += "&scope=timers%3Acancel";
    const allowed = await send("/authorize",allowedForm);
    assert.equal(allowed.status,303,await allowed.clone().text());
    const callback = new URL(allowed.headers.get("Location"));
    assert.equal(callback.origin + callback.pathname, cb);
    assert.equal(callback.searchParams.get("state"),"test-state");
    const issued = await send("/oauth/token",form({grant_type:"authorization_code",client_id,redirect_uri:cb,
      code:callback.searchParams.get("code"),code_verifier:verifier,resource:origin+"/mcp"}));
    assert.equal(issued.status,200,await issued.clone().text());
    const {access_token} = await issued.json();
    async function rpc(method, params={}) {
      const res = await send("/mcp",{method:"POST",headers:{"Content-Type":"application/json",
        Accept:"application/json, text/event-stream",Authorization:`Bearer ${access_token}`,
        "MCP-Protocol-Version":"2025-11-25"},body: JSON.stringify({jsonrpc:"2.0",id:1,method,params})});
      const value = await res.text();
      assert.equal(res.status,200,value);
      return value.startsWith("{") ? JSON.parse(value) : JSON.parse(value.match(/^data: (.*)$/m)[1]);
    }
    const tools = await rpc("tools/list");
    assert.deepEqual(tools.result.tools.map(t=>t.name),["create_reminder","list_active_timers","get_mac_status","cancel_reminder"]);
    const created = await rpc("tools/call",{name:"create_reminder",arguments:{title:"راجع البيلد",minutes:20}});
    assert.equal(JSON.parse(created.result.content[0].text).status,"saved");
    const status = await rpc("tools/call",{name:"get_mac_status"});
    assert.deepEqual(JSON.parse(status.result.content[0].text), {status:"online"});
    const cancelled = await rpc("tools/call",{name:"cancel_reminder", arguments:{reminderId}});
    assert.deepEqual(JSON.parse(cancelled.result.content[0].text), {status:"cancelled", reminderId});
    const revoked = await send("/setup",form({action:"revoke",secret:setup}));
    assert.equal(revoked.status,200);
    assert.equal((await send("/device/socket",{headers:wsHeaders})).status,401);
    const offline = await rpc("tools/call",{name:"create_reminder",arguments:{title:"لا يتنفذ متأخر",minutes:20}});
    assert.equal(offline.result.isError,true);
    assert.match(offline.result.content[0].text,/not connected/);
    const offlineStatus = await rpc("tools/call",{name:"get_mac_status"});
    assert.deepEqual(JSON.parse(offlineStatus.result.content[0].text), {status:"offline"});
    // A later assistant connection from the same browser doesn't ask for the setup key again.
    const remember = allowed.headers.getSetCookie().find(c => c.startsWith("__Host-tockpin-owner="))?.split(";")[0];
    assert.ok(remember, "approving with the setup key remembers this browser");
    const again = await send(authQuery,{headers:{Cookie:remember}});
    const againHtml = await again.text();
    assert.equal(again.status,200,againHtml);
    assert.doesNotMatch(againHtml,/name="secret"/);
    const againHandle = againHtml.match(/name="handle" value="([^"]+)"/)?.[1];
    const againCookies = again.headers.getSetCookie().map(c => c.split(";")[0]).filter(c => !c.startsWith("__Host-tockpin-owner="));
    const forgedOwner = "__Host-tockpin-owner=9999999999999." + "0".repeat(64);
    assert.equal((await send("/authorize",form({handle:againHandle,choice:"approve",scope:"timers:read"},
      {Cookie:[forgedOwner,...againCookies].join("; ")}))).status,403);
    const rememberedApproval = await send("/authorize",form({handle:againHandle,choice:"approve",scope:"timers:read"},
      {Cookie:[remember,...againCookies].join("; ")}));
    assert.equal(rememberedApproval.status,303,await rememberedApproval.clone().text());
  } finally { await mf.dispose(); }
});
