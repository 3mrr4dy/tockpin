import {OAuthProvider} from "@cloudflare/workers-oauth-provider";
import {mcpHandler} from "../RemoteMCP/src/index.mjs";
import {digest,equalDigest,randomSecret,validSecret} from "../RemoteMCP/src/pairing.mjs";
import {hash} from "./pairing.mjs";
import {setupStyle,setupScript} from "./setup-ui.mjs";
import {brandIcon} from "./setup-brand.mjs";
export {HostedEnrollment} from "./hosted-room.mjs";

const SCOPES = ["timers:cancel","timers:create","timers:read"];
const cookie = "__Host-tockpin-pilot";
const http = {"Cache-Control":"no-store","Referrer-Policy":"same-origin","X-Content-Type-Options":"nosniff"};
const page = (content, {status=200, headers, callbackOrigin="",script=false}={}) => {
  const h = new Headers(headers);
  for (const [k,v] of Object.entries(http)) h.set(k,v);
  h.set("Content-Type","text/html; charset=utf-8");
  h.set("Content-Security-Policy","default-src 'none'; frame-ancestors 'none'; base-uri 'none'; style-src 'self'; img-src 'self'; form-action 'self'"+
    (callbackOrigin ? " "+callbackOrigin : "")+"; connect-src 'self'; script-src "+(script ? "'self'" : "'none'"));
  return new Response("<!doctype html><html lang='en'><head><meta charset=utf-8><meta name=viewport content='width=device-width'><title>Tockpin</title>"+
    "<link rel='icon' href='/favicon.svg' type='image/svg+xml'><link rel='stylesheet' href='/setup.css'></head><body><main>"+
    "<div class='brand'><img src='/favicon.svg' alt=''>Tockpin</div>"+content+
    "</main></body></html>",{status,headers:h});
};
const fail = (status=403) => new Response(null,{status,headers:http});
const esc = s => String(s).replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"})[c]);
const room = (env,id) => env.ENROLLMENTS.getByName(id);
const post = (stub,path,data) => stub.fetch("https://tockpin.internal"+path,{
  method:"POST",body:JSON.stringify(data),headers:{"Content-Type":"application/json"}
});
// Assistants the hosted service accepts, by OAuth callback. PILOT_CALLBACKS can only narrow this list.
const ASSISTANTS = {
  "https://chatgpt.com/connector_platform_oauth_redirect": "ChatGPT",
  "https://claude.ai/api/mcp/auth_callback": "Claude",
  "https://claude.com/api/mcp/auth_callback": "Claude",
};
const callbacks = env => (env.PILOT_CALLBACKS ?? "").split(",").map(v=>v.trim()).filter(v=>ASSISTANTS[v]);
const callbackOrigins = env => [...new Set(callbacks(env).map(v=>new URL(v).origin))].join(" ");
// Without PILOT_INVITE, anyone with Tockpin can start a connection (public mode). Unapproved
// requests expire after 10 minutes. An optional PAIR_LIMITER rate-limit binding caps starts per address.
const openEnrollment = env => !env.PILOT_INVITE;
const bearer = req => req.headers.get("Authorization")?.match(/^Bearer ([a-f0-9]{64})$/)?.[1];
const cookieValue = req => req.headers.get("Cookie")?.match(/(?:^|;\s*)__Host-tockpin-pilot=([a-f0-9]{64})\.([a-f0-9]{64})(?:;|$)/);
async function input(req) {
  if (!req.headers.get("content-type")?.startsWith("application/json") || !req.body) return null;
  const reader = req.body.getReader();
  let data = "", bytes = 0;
  const decoder = new TextDecoder();
  while (true) {
    const {done,value} = await reader.read();
    if (done) break;
    bytes += value.byteLength;
    if (bytes > 2048) { await reader.cancel(); return null; }
    data += decoder.decode(value,{stream:true});
  }
  try { return JSON.parse(data+decoder.decode()); } catch { return null; }
}
const asset = (content,type) => new Response(content,{headers:{...http,"Content-Type":type}});
const approvalForm = (handle,client,assistant="your assistant") => '<form id="approval" method="post" action="/authorize" data-assistant="'+esc(assistant)+'">'+
  '<input type="hidden" name="handle" value="'+esc(handle)+'"><input type="hidden" name="client" value="'+esc(client)+'">'+
  '<noscript><button type="submit">Return to '+esc(assistant)+'</button></noscript></form><script src="/setup.js"></script>';

const defaultHandler = {
  async fetch(req,env) {
    const url = new URL(req.url), origin = url.origin, method = req.method;
    if (url.pathname === "/health" && method === "GET") return Response.json({status:"ok",mode:openEnrollment(env) ? "public" : "private-pilot"},{headers:http});
    if (url.pathname === "/pair/start" && method === "POST") {
      if (openEnrollment(env)) {
        const address = req.headers.get("CF-Connecting-IP") ?? "unknown";
        if (env.PAIR_LIMITER && !(await env.PAIR_LIMITER.limit({key:address})).success) return fail(429);
      } else {
        const pilot = bearer(req);
        if (!validSecret(env.PILOT_INVITE) || !pilot || !equalDigest(await digest(pilot),await digest(env.PILOT_INVITE))) return fail();
      }
      const data = await input(req);
      if (!data) return fail(400);
      const id = randomSecret();
      const initialized = await post(room(env,id),"/start",data);
      return initialized.ok ? Response.json({id},{headers:http}) : fail(400);
    }
    if (method === "GET" && url.pathname === "/favicon.svg") return asset(brandIcon,"image/svg+xml");
    if (method === "GET" && url.pathname === "/setup.css") return asset(setupStyle,"text/css; charset=utf-8");
    if (method === "GET" && url.pathname === "/setup.js") return asset(setupScript,"application/javascript; charset=utf-8");
    if (url.pathname === "/pair" && method === "GET") {
      const existing = Boolean(cookieValue(req));
      const names = [...new Set(callbacks(env).map(v=>ASSISTANTS[v]))];
      const opens = {ChatGPT:['https://chatgpt.com/plugins','Open ChatGPT'],Claude:['https://claude.ai/settings/connectors','Open Claude']};
      const where = {ChatGPT:'In ChatGPT, open Plugins and add a custom MCP server with OAuth.',
        Claude:'In Claude, open Settings, then Connectors, and add a custom connector.'};
      return page('<h1>Connect your assistant</h1><p id="pair-message"'+(existing?" hidden":"")+'>Start this setup from Tockpin on your Mac.</p>'+
        '<section id="next"'+(existing?"":" hidden")+'><p>Link '+esc(names.join(" or ") || "your assistant")+' to Tockpin. No account needed.</p>'+
        '<ol><li><span><strong>Copy the link.</strong></span></li>'+
        '<li><span><strong>Add Tockpin in your assistant.</strong> Name it Tockpin and paste the link. '+names.map(n=>esc(where[n])).join(" ")+'</span></li>'+
        '<li><span><strong>Approve on your Mac.</strong> Tockpin shows the request. After you approve, this browser returns to your assistant.</span></li></ol>'+
        '<div class="link"><input id="mcp-url" aria-label="Tockpin link" readonly value="'+esc(origin+"/mcp")+
        '"><button id="copy" type="button">Copy link</button></div>'+
        '<p aria-live="polite" class="hint" id="copy-state"></p>'+
        names.map(n=>'<a class="primary" href="'+opens[n][0]+'" target="_blank" rel="noopener noreferrer">'+opens[n][1]+'</a> ').join("")+
        '<footer>Use this same browser for every step. Timer history stays on your Mac.</footer></section><script src="/setup.js"></script>',{script:true});
    }
    if (url.pathname === "/pair/browser" && method === "POST") {
      if (req.headers.get("origin") !== origin) return fail();
      const data = await input(req);
      if (!validSecret(data?.id) || !validSecret(data?.claim)) return fail();
      if (!(await post(room(env,data.id),"/browser-ready",{claim:data.claim})).ok) return fail();
      return new Response(null,{status:204,headers:{...http,"Set-Cookie":
        cookie+"="+data.id+"."+data.claim+"; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=600"}});
    }
    const macRoute = url.pathname.match(/^\/pair\/([a-f0-9]{64})\/(poll|decision|socket|disconnect|state)$/);
    if (macRoute) {
      const [,id,action] = macRoute, token = bearer(req);
      if (!token) return fail(401);
      const stub = room(env,id);
      if (action === "socket" && method === "GET") return stub.fetch(new Request("https://tockpin.internal/device",req));
      if (method !== "POST") return fail(405);
      if (action === "poll") return post(stub,"/poll",{poll:token});
      if (action === "disconnect") return post(stub,"/revoke",{token});
      if (action === "state") return post(stub,"/state",{token});
      const data = await input(req);
      if (!data) return fail(400);
      return post(stub,"/decision",{poll:token,approve:data.approve,proof:data.proof});
    }
    if (url.pathname === "/authorize/status") {
      if (method !== "POST" || req.headers.get("origin") !== origin) return fail();
      const browser = cookieValue(req), payload = await input(req);
      if (!browser || typeof payload?.handle !== "string" || typeof payload?.client !== "string" ||
          payload.handle.length > 2048 || payload.client.length > 128) return fail();
      const result = await post(room(env,browser[1]),"/finish-status",{
        handleHash:await hash(payload.handle),oauthClientID:payload.client
      });
      return new Response(null,{status:result.status,headers:http});
    }
    if (url.pathname !== "/authorize") return fail(404);
    const enrollment = cookieValue(req);
    if (!enrollment) return page("<h1>Start on your Mac</h1><p>Use Tockpin to start this private connection in the same browser.</p>",{status:403});
    const [,id,claim] = enrollment;
    const api = env.OAUTH_PROVIDER;
    try {
      if (method === "GET") {
        const pending = await api.parseAuthRequest(req);
        if (pending.responseType !== "code" || pending.codeChallengeMethod !== "S256" ||
            !pending.codeChallenge || !pending.state || pending.resource !== origin+"/mcp" ||
            !callbacks(env).includes(pending.redirectUri)) return fail();
        const assistant = ASSISTANTS[pending.redirectUri];
        const scopes = SCOPES.filter(s=>pending.scope.includes(s));
        if (scopes.length === 0) return fail();
        const requestHash = await hash(url.search);
        const stub = room(env,id);
        const resumed = await post(stub,"/resume",{claim,requestHash,oauthClientID:pending.clientId});
        let handle, headers;
        if (resumed.ok) {
          ({handle} = await resumed.json());
        } else {
          if (resumed.status !== 404) return page("<h1>Restart from Tockpin</h1><p>This connection request is different or expired. Start a new request from your Mac.</p>",{status:403});
          ({handle,headers} = await api.beginConsent(pending));
          if (!(await post(stub,"/attach",{id,claim,handle,handleHash:await hash(handle),requestHash,
            oauthClientID:pending.clientId,client:assistant,scopes,audience:origin})).ok) return fail();
        }
        return page('<h1>Approve on your Mac</h1><p>Tockpin opened a permission request. Approve or decline it there.</p>'+
          '<p id="wait-hint" class="hint" role="status">Waiting for your Mac. This page will return to '+esc(assistant)+' automatically.</p>'+
          approvalForm(handle,pending.clientId,assistant),{headers,callbackOrigin:new URL(pending.redirectUri).origin,script:true});
      }
      if (method === "POST" && req.headers.get("origin") === origin &&
          req.headers.get("content-type")?.startsWith("application/x-www-form-urlencoded")) {
        if (!req.body) return fail(400);
        const reader = req.body.getReader();
        let chunks = "", bytes = 0;
        const decoder = new TextDecoder();
        while (true) {
          const {done,value} = await reader.read();
          if (done) break;
          bytes += value.byteLength;
          if (bytes > 2048) { await reader.cancel(); return fail(413); }
          chunks += decoder.decode(value,{stream:true});
        }
        const form = new URLSearchParams(chunks+decoder.decode());
        const handle = form.get("handle"), client = form.get("client");
        if (!handle || !client) return fail(400);
        const result = await post(room(env,id),"/finish",{handleHash:await hash(handle),oauthClientID:client});
        if (!result.ok) return page('<h1>Waiting for your Mac</h1><p id="wait-hint" role="status">Approve in Tockpin. If the request expired, start again.</p>'+
          approvalForm(handle,client),{status:409,callbackOrigin:callbackOrigins(env),script:true});
        const {approved,scopes} = await result.json();
        const allowedScopes = [...scopes,"offline_access"];
        if (!approved) {
          const denied = await api.denyConsent(req,handle);
          denied.headers.set("Referrer-Policy","no-referrer");
          return new Response(null,{headers:denied.headers,status:303});
        }
        const consent = await api.approveConsent(req,handle,{scope:allowedScopes});
        const {redirectTo} = await api.completeAuthorization({userId:id,request:consent.request,
          scope:consent.request.scope,metadata:{},props:{enrollment:id,scopes}});
        consent.headers.set("Location",redirectTo);
        consent.headers.set("Referrer-Policy","no-referrer");
        consent.headers.set("Cache-Control","no-store");
        consent.headers.append("Set-Cookie",cookie+"=; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=0");
        return new Response(null,{status:303,headers:consent.headers});
      }
      return fail(405);
    } catch { return page("<h1>Connection expired</h1><p>Start again from Tockpin.</p>",{status:400}); }
  }
};
export default {
  fetch(req,env,ctx) {
    const origin = new URL(req.url).origin;
    if (!env.PILOT_ORIGIN || origin !== env.PILOT_ORIGIN || !origin.startsWith("https://")) return fail(404);
    return new OAuthProvider({
      authorizeEndpoint:"/authorize",tokenEndpoint:"/oauth/token",clientRegistrationEndpoint:"/oauth/register",
      scopesSupported:[...SCOPES,"offline_access"],apiRoute:"/mcp",
      resourceMetadata:{resource:origin+"/mcp",authorization_servers:[origin]},defaultHandler,
      apiHandler:{
        async fetch(request,bindings,context) {
          const id = context.props?.enrollment;
          if (!validSecret(id)) return fail(401);
          const stub = room(bindings,id);
          if (!(await stub.fetch("https://tockpin.internal/grant-status")).ok) return fail(401);
          const response = await mcpHandler(request,bindings,context,stub);
          if (response.ok) await post(stub,"/assistant-seen",{});
          return response;
        }
      }
    }).fetch(req,env,ctx);
  }
};
