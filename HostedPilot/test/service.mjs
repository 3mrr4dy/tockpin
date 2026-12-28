// Runs the hosted Worker in Miniflare and walks through a connection as the Mac, the browser and the assistant.
import assert from "node:assert/strict";
import {build} from "../../RemoteMCP/node_modules/esbuild/lib/main.js";
import {Miniflare} from "../../RemoteMCP/node_modules/miniflare/dist/src/index.js";
import {hash,signedApproval} from "../pairing.mjs";

export const origin = "https://pilot-tockpin.test";
export const chatgpt = "https://chatgpt.com/connector_platform_oauth_redirect", claude = "https://claude.ai/api/mcp/auth_callback";
export const random = () => Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("hex");
export const json = (data,token,headers={}) => ({method:"POST",headers:{"Content-Type":"application/json",...(token ? {Authorization:"Bearer "+token}:{}),...headers},body:JSON.stringify(data)});
export const form = (data,headers={}) => ({method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded",...headers},body:new URLSearchParams(data).toString()});
export const bundle = (entry,options={}) => build({entryPoints:[new URL(entry,import.meta.url).pathname],bundle:true,format:"esm",platform:"neutral",
  nodePaths:[new URL("../../RemoteMCP/node_modules",import.meta.url).pathname],mainFields:["module","main"],conditions:["workerd","worker"],
  external:["node:*","cloudflare:*"],write:false,...options}).then(r=>r.outputFiles[0].text);
const worker = bundle("../worker.mjs");

export async function service(t,{bindings={},...options}={}) {
  const runtime = new Miniflare({modules:true,script:await worker,compatibilityDate:"2026-08-05",
    compatibilityFlags:["nodejs_compat","global_fetch_strictly_public"],
    bindings:{PILOT_ORIGIN:origin,PILOT_CALLBACKS:[chatgpt,claude,"https://claude.com/api/mcp/auth_callback"].join(","),...bindings},
    durableObjects:{ENROLLMENTS:{className:"HostedEnrollment",useSQLite:true}},...options});
  t.after(()=>runtime.dispose());
  return (path,opts={}) => runtime.dispatchFetch(origin+path,{...opts,redirect:"manual"});
}

export async function begin(fetch) {
  const keys = await crypto.subtle.generateKey({name:"ECDSA",namedCurve:"P-256"},true,["sign","verify"]);
  const key = Buffer.from(await crypto.subtle.exportKey("raw",keys.publicKey)).toString("hex");
  const claim = random(), poll = random();
  const start = await fetch("/pair/start",json({key,claimHash:await hash(claim),pollHash:await hash(poll)}));
  assert.equal(start.status,200);
  const {id} = await start.json();
  const browser = await fetch("/pair/browser",json({id,claim},null,{Origin:origin}));
  return {id,poll,keys,cookie:browser.headers.getSetCookie()[0].split(";")[0]};
}

export async function register(fetch,callback) {
  const answer = await fetch("/oauth/register",json({redirect_uris:[callback],client_name:"Test",token_endpoint_auth_method:"none"}));
  assert.equal(answer.status,201,await answer.clone().text());
  return (await answer.json()).client_id;
}

export async function authorize(fetch,mac,callback,scope="timers:cancel timers:create timers:read") {
  const client_id = await register(fetch,callback), verifier = random();
  const code_challenge = Buffer.from(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(verifier))).toString("base64url");
  const shown = await fetch("/authorize?"+new URLSearchParams({client_id,redirect_uri:callback,response_type:"code",scope,
    resource:origin+"/mcp",code_challenge,code_challenge_method:"S256",state:"test-state"}),{headers:{Cookie:mac.cookie}});
  const html = await shown.text();
  assert.equal(shown.status,200,html);
  const handle = html.match(/name="handle" value="([^"]+)"/)[1];
  const cookie = [mac.cookie,...shown.headers.getSetCookie().map(v=>v.split(";")[0])].join("; ");
  const finish = () => fetch("/authorize",form({handle,client:client_id},{Origin:origin,Cookie:cookie}));
  return {client_id,verifier,finish,callback};
}

export async function decide(fetch,mac,approve) {
  const {consent} = await (await fetch("/pair/"+mac.id+"/poll",json({},mac.poll))).json();
  const proof = approve ? Buffer.from(await crypto.subtle.sign({name:"ECDSA",hash:"SHA-256"},mac.keys.privateKey,signedApproval(consent))).toString("hex") : undefined;
  const answer = await fetch("/pair/"+mac.id+"/decision",json({approve,proof},mac.poll));
  assert.equal(answer.status,200);
  return {consent,token:(await answer.json()).token};
}

export async function connect(fetch,callback=claude) {
  const mac = await begin(fetch), request = await authorize(fetch,mac,callback);
  const {token,consent} = await decide(fetch,mac,true);
  const done = await request.finish();
  assert.equal(done.status,303);
  const back = new URL(done.headers.get("location"));
  const answer = await fetch("/oauth/token",form({grant_type:"authorization_code",client_id:request.client_id,redirect_uri:callback,
    code:back.searchParams.get("code"),resource:origin+"/mcp",code_verifier:request.verifier}));
  assert.equal(answer.status,200,await answer.clone().text());
  return {...mac,...request,token,consent,back,tokens:await answer.json(),path:"/pair/"+mac.id};
}

export const refresh = (fetch,link,refresh_token=link.tokens.refresh_token) =>
  fetch("/oauth/token",form({grant_type:"refresh_token",client_id:link.client_id,refresh_token,resource:origin+"/mcp"}));

export const mcp = (fetch,token,method,params={},version="2025-11-25") => fetch("/mcp",{...json({jsonrpc:"2.0",id:1,method,params}),
  headers:{Authorization:"Bearer "+token,"Content-Type":"application/json",Accept:"application/json, text/event-stream","MCP-Protocol-Version":version}});
export async function result(response) {
  const body = await response.text();
  return JSON.parse(body.split("\n").find(line=>line.startsWith("data: "))?.slice(6) ?? body).result;
}

export async function open(fetch,link,answer=()=>{}) {
  const response = await fetch(link.path+"/socket",{headers:{Upgrade:"websocket",Authorization:"Bearer "+link.token}});
  assert.equal(response.status,101);
  const socket = response.webSocket;
  socket.accept();
  const closed = new Promise(done=>socket.addEventListener("close",done));
  socket.addEventListener("message",event=>{
    const command = JSON.parse(event.data), reply = answer(command);
    if (reply) socket.send(JSON.stringify({version:1,id:command.id,...reply}));
  });
  return {socket,closed};
}
