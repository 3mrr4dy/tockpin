import {AuthorizationError,OAuthProvider} from "@cloudflare/workers-oauth-provider";
import {mcpHandler} from "../RemoteMCP/src/index.mjs";
import {digest,equalDigest,randomSecret,validSecret} from "../RemoteMCP/src/pairing.mjs";
import {hash} from "./pairing.mjs";
import {setupStyle,setupScript} from "./setup-ui.mjs";
import {brandIcon} from "./setup-brand.mjs";
import {MAX_CLIENT_ID,accepts,assistantFor,register} from "./assistants.mjs";
import {ConnectionEnded,OAuthStore} from "./oauth-store.mjs";
import {log,problem} from "./log.mjs";
import {network} from "./network.mjs";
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
const unsupported = () => page("<h1>Tockpin can’t accept this request</h1><p>Remove Tockpin from your assistant, then connect again from Tockpin on your Mac.</p>",{status:403});
const esc = s => String(s).replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"})[c]);
const room = (env,id) => env.ENROLLMENTS.getByName(id);
const post = (stub,path,data) => stub.fetch("https://tockpin.internal"+path,{
  method:"POST",body:JSON.stringify(data),headers:{"Content-Type":"application/json"}
});
// Without PILOT_INVITE, anyone with Tockpin can start a connection (public mode). Unapproved
// requests expire after 10 minutes. The optional PAIR_LIMITER and CALL_LIMITER rate-limit bindings cap
// starts per address and tool calls per connection.
const openEnrollment = env => !env.PILOT_INVITE;
const allowed = async (limiter,key) => !limiter || (await limiter.limit({key})).success;
const GRANT_LIFE = 90 * 86_400;
const bearer = req => req.headers.get("Authorization")?.match(/^Bearer ([a-f0-9]{64})$/)?.[1];
const cookieValue = req => req.headers.get("Cookie")?.match(/(?:^|;\s*)__Host-tockpin-pilot=([a-f0-9]{64})\.([a-f0-9]{64})(?:;|$)/);
// Null when the body is larger than anything the service expects.
async function text(req,limit) {
  if (!req.body) return "";
  const reader = req.body.getReader();
  let data = "", bytes = 0;
  const decoder = new TextDecoder();
  while (true) {
    const {done,value} = await reader.read();
    if (done) break;
    bytes += value.byteLength;
    if (bytes > limit) { await reader.cancel(); return null; }
    data += decoder.decode(value,{stream:true});
  }
  return data+decoder.decode();
}
async function input(req,limit=2048) {
  if (!req.headers.get("content-type")?.startsWith("application/json")) return null;
  try { return JSON.parse(await text(req,limit)); } catch { return null; }
}
const asset = (content,type) => new Response(content,{headers:{...http,"Cache-Control":"public, max-age=3600","Content-Type":type}});
const approvalForm = (handle,client,assistant="your assistant") => '<form id="approval" method="post" action="/authorize" data-assistant="'+esc(assistant)+'">'+
  '<input type="hidden" name="handle" value="'+esc(handle)+'"><input type="hidden" name="client" value="'+esc(client)+'">'+
  '<noscript><button type="submit">Return to '+esc(assistant)+'</button></noscript></form><script src="/setup.js"></script>';

const defaultHandler = {
  async fetch(req,env) {
    const url = new URL(req.url), origin = url.origin, method = req.method;
    if (url.pathname === "/health" && method === "GET") {
      await room(env,"health").ping();
      return Response.json({status:"ok",mode:openEnrollment(env) ? "public" : "private-pilot"},{headers:http});
    }
    if (url.pathname === "/pair/start" && method === "POST") {
      if (openEnrollment(env)) {
        if (!(await allowed(env.PAIR_LIMITER,network(req.headers.get("CF-Connecting-IP"))))) {
          log("start_limited");
          return new Response(null,{status:429,headers:{...http,"Retry-After":"60"}});
        }
      } else {
        const pilot = bearer(req);
        if (!validSecret(env.PILOT_INVITE) || !pilot || !equalDigest(await digest(pilot),await digest(env.PILOT_INVITE))) return fail();
      }
      const data = await input(req);
      if (!data) return fail(400);
      const id = randomSecret();
      const initialized = await post(room(env,id),"/start",data);
      if (!initialized.ok) return fail(400);
      log("start");
      return Response.json({id},{headers:http});
    }
    if (method === "GET" && url.pathname === "/favicon.svg") return asset(brandIcon,"image/svg+xml");
    if (method === "GET" && url.pathname === "/setup.css") return asset(setupStyle,"text/css; charset=utf-8");
    if (method === "GET" && url.pathname === "/setup.js") return asset(setupScript,"application/javascript; charset=utf-8");
    if (url.pathname === "/pair" && method === "GET") {
      // A hand-off, not a page to read: it ties this browser to the Mac's request, then goes
      // straight to the assistant's connector settings. The Mac has already copied the link.
      const assistant = url.searchParams.get("to") === "claude" ? "Claude" : "ChatGPT";
      // Claude can open its form with the link already filled in. ChatGPT has no such address.
      const settings = assistant === "Claude" ? "https://claude.ai/customize/connectors?"+new URLSearchParams({
        modal:"add-custom-connector",connectorName:"Tockpin",connectorUrl:origin+"/mcp"}) : "https://chatgpt.com/plugins";
      if (!accepts(env,assistant)) return page("<h1>Not available</h1><p>This service doesn’t accept "+assistant+" yet.</p>",{status:404});
      // Tockpin opens this page itself, which browsers report as "none". If a link on another site
      // led here, this may be somebody else's Mac, so the person has to say so first.
      const outside = ["cross-site","same-site"].includes(req.headers.get("Sec-Fetch-Site"));
      if (outside) return page('<h1 id="opening" data-to="'+esc(settings)+'" data-ask="yes">Connect '+esc(assistant)+' to your Mac?</h1>'+
        '<p id="pair-message">Continue only if you just clicked Connect in Tockpin on your own Mac.</p><button id="pair-go" type="button">Continue</button><script src="/setup.js"></script>',{script:true});
      return page('<h1 id="opening" data-to="'+esc(settings)+'">Opening '+esc(assistant)+'…</h1>'+
        '<p id="pair-message">'+(assistant === "Claude" ? "Add Tockpin there" : "Paste the Tockpin link there")+', then approve on your Mac.</p>'+
        '<noscript><a class="primary" href="'+esc(settings)+'">Open '+esc(assistant)+'</a></noscript><script src="/setup.js"></script>',{script:true});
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
          payload.handle.length > 2048 || payload.client.length > MAX_CLIENT_ID) return fail();
      const result = await post(room(env,browser[1]),"/finish-status",{
        handleHash:await hash(payload.handle),oauthClientID:payload.client
      });
      return new Response(null,{status:result.status,headers:http});
    }
    if (url.pathname !== "/authorize") return fail(404);
    const enrollment = cookieValue(req);
    if (!enrollment) return page("<h1>Start on your Mac</h1><p>Open Tockpin on your Mac, choose Connect in its Assistants settings, and finish in the browser it opens.</p>",{status:403});
    const [,id,claim] = enrollment;
    const api = env.OAUTH_PROVIDER;
    try {
      if (method === "GET") {
        let pending;
        try { pending = await api.parseAuthRequest(req); }
        catch (error) {
          if (!(error instanceof AuthorizationError)) throw error;
          log("authorize_refused");
          return unsupported();
        }
        if (pending.responseType !== "code" || pending.codeChallengeMethod !== "S256" ||
            !pending.codeChallenge || !pending.state || pending.resource !== origin+"/mcp" ||
            !assistantFor(env,pending.redirectUri)) return unsupported();
        const assistant = assistantFor(env,pending.redirectUri);
        // A request that names no permission asks for the usual ones. The Mac shows them before anything is approved.
        const named = pending.scope.some(s=>s !== "offline_access");
        const scopes = SCOPES.filter(s=>!named || pending.scope.includes(s));
        if (scopes.length === 0) return unsupported();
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
        const sent = await text(req,2048);
        if (sent === null) return fail(413);
        const form = new URLSearchParams(sent);
        const handle = form.get("handle"), client = form.get("client");
        if (!handle || !client) return fail(400);
        const result = await post(room(env,id),"/finish",{handleHash:await hash(handle),oauthClientID:client});
        if (!result.ok) return page('<h1>Waiting for your Mac</h1><p id="wait-hint" role="status">Approve in Tockpin. If the request expired, start again.</p>'+
          approvalForm(handle,client),{status:409,callbackOrigin:"https://chatgpt.com https://claude.ai https://claude.com",script:true});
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
    } catch (error) {
      problem("authorize_failed",error);
      if (!(error instanceof AuthorizationError || error instanceof ConnectionEnded)) return page("<h1>Tockpin is busy</h1><p>The connection service can’t be reached right now. Wait a few minutes, then start again from Tockpin on your Mac.</p>",{status:503,headers:{"Retry-After":"60"}});
      return page("<h1>Connection expired</h1><p>Start again from Tockpin.</p>",{status:400});
    }
  }
};
// A busy or unavailable service must read as "try later", never as "your connection is gone".
const unavailable = () => new Response(JSON.stringify({error:"temporarily_unavailable",
  error_description:"Tockpin’s connection service is busy or unavailable. Your connection is still saved. Try again in a few minutes."}),
  {status:503,headers:{...http,"Content-Type":"application/json","Retry-After":"60"}});

async function registration(req,env) {
  if (req.method === "OPTIONS") return null;
  if (req.method !== "POST") return new Response(null,{status:405,headers:{...http,Allow:"POST"}});
  const registered = register(env,await input(req,16_384));
  if (registered) return Response.json(registered,{status:201,headers:{...http,"Access-Control-Allow-Origin":"*"}});
  log("registration_refused");
  return Response.json({error:"invalid_redirect_uri",
    error_description:"Tockpin connects to ChatGPT and to Claude on the web, desktop and mobile. Other apps can use a self-hosted Tockpin server."},
    {status:400,headers:{...http,"Access-Control-Allow-Origin":"*"}});
}

const apiHandler = {
  async fetch(request,env,context) {
    const id = context.props?.enrollment;
    if (!validSecret(id)) return fail(401);
    // The connection was checked when its token was read. This only adds a limit and a count to each call.
    const mac = {fetch:async command=>{
      if (!(await allowed(env.CALL_LIMITER,id))) { log("call_limited"); return Response.json({status:"rate_limited"}); }
      return room(env,id).fetch(command);
    }};
    // An assistant may hold a token for fewer permissions than the Mac allowed.
    const scopes = context.props.scopes.filter(s=>context.auth?.scope?.includes(s) ?? true);
    // Access is by bearer token, which no web page can attach by itself, so Origin decides nothing here.
    const headers = new Headers(request.headers);
    headers.delete("Origin");
    return mcpHandler(new Request(request,{headers}),env,{props:{...context.props,scopes},auth:context.auth,waitUntil:p=>context.waitUntil(p)},mac);
  }
};

const oauthError = (status,error,error_description,headers) => Response.json({error,error_description},
  {status,headers:{...http,"Access-Control-Allow-Origin":"*",...headers}});

// Token requests are small forms. Read them here, with a limit on their size and on how often one
// connection may ask, and give the library a fresh copy.
async function tokenRequest(req,env) {
  const sent = await text(req,16_384);
  if (sent === null) return {answer:oauthError(413,"invalid_request","Request is too large")};
  const fields = new URLSearchParams(sent), id = (fields.get("refresh_token") ?? "").split(":")[0];
  if (validSecret(id) && !(await allowed(env.CALL_LIMITER,"refresh:"+id))) {
    log("refresh_limited");
    return {answer:oauthError(429,"temporarily_unavailable","Too many requests. Try again in a minute.",{"Retry-After":"60"})};
  }
  return {request:new Request(req.url,{method:"POST",headers:req.headers,body:sent})};
}

async function serve(req,env,ctx,url) {
  const origin = url.origin;
  if (url.pathname === "/oauth/register") {
    const answer = await registration(req,env);
    if (answer) return answer;
  }
  const exchange = url.pathname === "/oauth/token" && req.method === "POST";
  if (exchange) {
    const {answer,request} = await tokenRequest(req,env);
    if (answer) return answer;
    req = request;
  }
  const store = new OAuthStore(env,room,{browser:cookieValue(req)?.[1],request:url.pathname === "/mcp",exchange});
  const bindings = {...env,OAUTH_KV:store};
  const response = await new OAuthProvider({
    authorizeEndpoint:"/authorize",tokenEndpoint:"/oauth/token",clientRegistrationEndpoint:"/oauth/register",
    scopesSupported:[...SCOPES,"offline_access"],apiRoute:"/mcp",
    // A connection stays while the assistant keeps using it and ends after 90 unused days.
    refreshTokenTTL:GRANT_LIFE,refreshTokenIdleTTL:GRANT_LIFE,
    resourceMetadata:{resource:origin+"/mcp",authorization_servers:[origin],resource_name:"Tockpin",scopes_supported:SCOPES},
    onError({status,internal}) {
      // Expired tokens are part of normal use: the assistant refreshes and carries on.
      if (internal?.reason !== "token_expired" && internal?.reason !== "token_not_found") log("oauth_error",{status,category:internal?.category,reason:internal?.reason});
    },
    defaultHandler,apiHandler
  }).fetch(req,bindings,ctx);
  await store.flush();
  if (req.method !== "GET" || url.pathname !== "/.well-known/oauth-authorization-server" || !response.ok) return response;
  // Every client is public, so don't offer secrets that registration never hands out.
  return Response.json({...await response.json(),token_endpoint_auth_methods_supported:["none"]},{headers:response.headers});
}

export default {
  async fetch(req,env,ctx) {
    const url = new URL(req.url), origin = url.origin;
    if (!env.PILOT_ORIGIN || origin !== env.PILOT_ORIGIN || !origin.startsWith("https://")) return fail(404);
    try { return await serve(req,env,ctx,url); }
    catch (error) {
      // The person disconnected in the same moment. Asking again is what tells the assistant.
      problem(error instanceof ConnectionEnded ? "ended_during_request" : "unavailable",error);
      return unavailable();
    }
  }
};
