// The assistants the hosted service accepts, and the OAuth clients that stand for them.
//
// Every copy of ChatGPT or Claude registers itself before it connects, and the answer is always the
// same: a public client that may only return to that assistant. So registration stores nothing. The
// client ID names the assistant, and the full record is rebuilt from it whenever it is needed.
const STABLE = {
  "https://chatgpt.com/connector_platform_oauth_redirect": "ChatGPT",
  "https://claude.ai/api/mcp/auth_callback": "Claude",
  "https://claude.com/api/mcp/auth_callback": "Claude",
};
// ChatGPT gives a connector its own callback when it can't use the stable one.
const OWN = /^https:\/\/chatgpt\.com\/connector\/oauth\/([A-Za-z0-9_-]{1,128})$/;
const CLIENT = /^tockpin-(?:claude|chatgpt(?:\.([A-Za-z0-9_-]{1,128}))?)$/;
export const MAX_CLIENT_ID = 160;

// PILOT_CALLBACKS can only narrow the list above.
const enabled = env => (env.PILOT_CALLBACKS ?? "").split(",").map(v=>v.trim()).filter(v=>Object.hasOwn(STABLE,v));
export const accepts = (env,assistant) => enabled(env).some(v=>STABLE[v] === assistant);
export function assistantFor(env,callback) {
  if (typeof callback !== "string") return undefined;
  if (enabled(env).includes(callback)) return STABLE[callback];
  return OWN.test(callback) && accepts(env,"ChatGPT") ? "ChatGPT" : undefined;
}

export function client(env,id) {
  const match = typeof id === "string" ? id.match(CLIENT) : null;
  const assistant = match && (id.startsWith("tockpin-claude") ? "Claude" : "ChatGPT");
  if (!assistant || !accepts(env,assistant)) return null;
  const redirectUris = enabled(env).filter(v=>STABLE[v] === assistant);
  if (match[1]) redirectUris.push("https://chatgpt.com/connector/oauth/"+match[1]);
  return {clientId:id,clientName:assistant,redirectUris,grantTypes:["authorization_code","refresh_token"],
    responseTypes:["code"],tokenEndpointAuthMethod:"none",authMethodExplicit:true};
}

// RFC 7591 lets a server replace what a client asked for, so callbacks of other apps are dropped
// and the answer says what was registered.
export function register(env,request) {
  const asked = Array.isArray(request?.redirect_uris) ? request.redirect_uris.slice(0,20) : [];
  const kept = asked.filter(uri=>assistantFor(env,uri));
  const assistant = assistantFor(env,kept[0]);
  if (!assistant) return null;
  const own = kept.map(uri=>uri.match(OWN)?.[1]).find(Boolean);
  const id = assistant === "Claude" ? "tockpin-claude" : "tockpin-chatgpt"+(own ? "."+own : "");
  const record = client(env,id);
  return {client_id:id,client_name:assistant,redirect_uris:kept.filter(uri=>record.redirectUris.includes(uri)),
    grant_types:record.grantTypes,response_types:record.responseTypes,token_endpoint_auth_method:"none"};
}
