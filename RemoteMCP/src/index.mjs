import { OAuthProvider } from "@cloudflare/workers-oauth-provider";
import { McpServer } from "@modelcontextprotocol/server";
import { createMcpHandler } from "agents/mcp/server";
import { z } from "zod";
import { digest, equalDigest, validSecret } from "./pairing.mjs";
import { MAX_TITLE_SCALARS, TITLE_RULE, validTitle } from "./commands.mjs";
export { DeviceRoom } from "./device-room.mjs";

const SCOPES = ["timers:read", "timers:create", "timers:cancel"];
const GRANTS = [...SCOPES, "offline_access"];
const OWNER = "tockpin-owner";
const HTTP = { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer", "X-Content-Type-Options": "nosniff",
  "Content-Security-Policy": "default-src 'none'; base-uri 'none'; form-action 'self'; style-src 'self'; frame-ancestors 'none'" };
const SETUP_CSS = `
:root{color-scheme:light dark;--bg:#f2f2ef;--surface:#fff;--ink:#232322;--muted:#5f5d58;--line:#deddd7;--accent:#c94115;--focus:#a82e11}
@media(prefers-color-scheme: dark){:root{--bg:#181817;--surface:#232321;--ink:#f6f3ed;--muted:#bcb8ad;--line:#41403b;--accent:#ed7449;--focus:#ff986d}}
*{box-sizing:border-box}
body{margin:0;min-height:100svh;padding:clamp(24px,8vw,100px) 16px;background:radial-gradient(ellipse at top, color-mix(in srgb,var(--accent) 9%,transparent),transparent 60%),var(--bg);color:var(--ink);font:15px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
main{max-width:500px;margin:0 auto;padding:clamp(22px,6vw,42px);border:1px solid var(--line);border-radius:28px;background:var(--surface);box-shadow:0 20px 60px #00000013}
.brand{display:flex;gap:11px;align-items:center;font-weight:700;letter-spacing:.01em}
.mark{width:28px;height:28px;display:inline-grid;place-items:center;border-radius:9px;background:var(--accent);color:#17120e}
.mark:after{content:"";width:11px;height:11px;border:2px solid currentColor;border-top-color:transparent;border-radius:50%;transform:rotate(25deg)}
h1{font-size:clamp(26px,6vw,38px);line-height:1.1;letter-spacing:-.035em;margin:26px 0 12px}
p{margin:0 0 16px;color:var(--muted)}
form{display:grid;gap:12px}
label{display:grid;gap:6px;font-weight:650}
label.choice{display:flex;align-items:center;gap:9px}
input[type=password]{width:100%;min-height:45px;border:1px solid var(--line);background:var(--bg);color:var(--ink);border-radius:11px;padding:10px 13px;font:inherit}
button,a.primary{font:inherit;font-weight:700;min-height:44px;padding:10px 14px;border-radius:11px;border:1px solid transparent;cursor:pointer;text-align:center;text-decoration:none}
button.primary,a.primary{display:block;background:var(--accent);color:white}
@media(prefers-color-scheme: dark){button.primary,a.primary{color:#200d07}}
.secondary{background:transparent;color:var(--muted);border-color:var(--line)}
.secondary:hover{color:var(--ink)}
a{color:var(--focus)}
:focus-visible{outline:2px solid var(--focus);outline-offset:3px}
small,.help{display:block;color:var(--muted)}
footer{margin-top:23px;padding-top:17px;border-top:1px solid var(--line);color:var(--muted)}
code{display:block;font:12px/1.5 ui-monospace,monospace;overflow-wrap:anywhere;margin-top:6px}
`;
const escape = (s) => String(s ?? "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"})[c]);
function html(inner, status = 200, extra, approvedCallbackOrigin) {
  const headers = new Headers(extra);
  for (const [key, value] of Object.entries(HTTP)) headers.set(key, value);
  // A no-referrer policy on a form page can make navigation POSTs send Origin: null.
  // Retain the exact-origin CSRF check, but never disclose referrers outside this site.
  headers.set("Referrer-Policy", "same-origin");
  // Some browsers check form-action against the redirect target as well. Only
  // this consent page may return to the origin already verified by the OAuth
  // provider; setup forms and all other pages remain same-origin only.
  if (approvedCallbackOrigin) {
    headers.set("Content-Security-Policy",
      HTTP["Content-Security-Policy"].replace("form-action 'self';", "form-action 'self' " + approvedCallbackOrigin + ";"));
  }
  headers.set("Content-Type", "text/html; charset=utf-8");
  return new Response(`<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Tockpin · Mac setup</title><link rel="stylesheet" href="/setup.css"><main><div class="brand"><span class="mark" aria-hidden="true"></span>Tockpin</div>${inner}</main>`, { status, headers });
}
const room = (env) => env.DEVICE_ROOM.getByName(OWNER);
const subrequest = (path, body, headers = {}) => new Request(`https://tockpin.internal${path}`, {
  method: "POST", body: JSON.stringify(body), headers: { ...headers, "Content-Type": "application/json" },
});
const toText = (text, isError = false) => ({ content: [{type: "text", text}], isError });
const acknowledged = {
  not_sent: "Nothing was sent: the person's Mac is not connected. Ask them to wake the Mac, open Tockpin and check that it is online, then try again.",
  busy: "Nothing was sent: the Mac is still working on earlier requests. Wait a few seconds, then try once more.",
  rate_limited: "Nothing was sent: too many requests in the last minute. Wait a minute, then try once more.",
  removed: "Nothing was sent: this connection was removed. Ask the person to connect again from Tockpin on their Mac.",
  unconfirmed: "The Mac did not answer in time. It may be asleep or offline, and the change may or may not have happened. Check list_active_timers before retrying.",
};
const unanswered = "The Mac did not answer in time. It may be asleep or offline. Nothing was changed, so it is safe to try once more.";
const clock = " If this keeps happening, the date and time on the Mac may be wrong.";
const READS = ["list_active_timers", "get_mac_status"];
const refused = {
  create_reminder: "The Mac did not save the reminder. Ask the person to check Tockpin on their Mac." + clock,
  cancel_reminder: "The Mac did not cancel anything. The reminder may have already ended: check list_active_timers." + clock,
};
async function askDevice(deviceRoom, tool, args) {
  const unconfirmed = READS.includes(tool) ? unanswered : acknowledged.unconfirmed;
  try {
    const response = await deviceRoom.fetch(subrequest("/command", {tool, arguments: args}));
    if (response.status === 400) return toText("Nothing was sent: the request was invalid. " + (tool === "create_reminder" ? TITLE_RULE + " and 1–999 minutes." : "Check the arguments."), true);
    if (response.status === 403) return toText(acknowledged.removed, true);
    if (!response.ok) return toText(unconfirmed, true);
    const result = await response.json();
    if (result.status === "saved") return toText(JSON.stringify(result));
    if (["listed", "online", "cancelled"].includes(result.status)) return toText(JSON.stringify(result));
    if (tool === "get_mac_status") {
      if (result.status === "not_sent") return toText(JSON.stringify({ status: "offline" }));
      return toText(JSON.stringify({ status: "unknown", reason: result.status === "unconfirmed" ? unanswered : acknowledged[result.status] ?? "The Mac answered, but refused the request." + clock }));
    }
    if (result.status === "rejected") return toText(refused[tool] ?? "The Mac refused the request. Ask the person to check Tockpin on their Mac." + clock, true);
    return toText(result.status === "unconfirmed" ? unconfirmed : acknowledged[result.status] ?? unconfirmed, true);
  } catch { return toText(unconfirmed, true); }
}

export function mcpHandler(request, env, ctx, deviceRoom = room(env)) {
  const scopes = ctx.props?.scopes;
  return createMcpHandler(() => {
    const server = new McpServer({ name: "Tockpin", version: "0.1.0" });
    if (scopes?.includes("timers:create")) server.registerTool("create_reminder", {
      title: "Start a reminder",
      description: `Start a one-off reminder on the paired Mac. The title is one line of at most ${MAX_TITLE_SCALARS} characters. Do not retry a result reported as unconfirmed.`,
      inputSchema: z.object({title: z.string().min(1).max(MAX_TITLE_SCALARS * 2).refine(validTitle, TITLE_RULE), minutes: z.number().int().min(1).max(999)}),
      annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true },
    }, (args) => askDevice(deviceRoom, "create_reminder", args));
    if (scopes?.includes("timers:read")) server.registerTool("list_active_timers", {
      title: "List active timers",
      description: "Read active timer titles and deadlines from the paired Mac. Does not read history.",
      annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true },
    }, () => askDevice(deviceRoom, "list_active_timers", {}));
    if (scopes?.includes("timers:read")) server.registerTool("get_mac_status", {
      title: "Check the Mac",
      description: "Check whether the paired Mac is responding now. Does not read timers or history.",
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true },
    }, () => askDevice(deviceRoom, "get_mac_status", {}));
    if (scopes?.includes("timers:cancel")) server.registerTool("cancel_reminder", {
      title: "Cancel a reminder",
      description: "Cancel one active Tockpin reminder chosen by the user, by its exact ID from list_active_timers. Does not cancel tasks, delete history or retry an unconfirmed result.",
      inputSchema: z.object({ reminderId: z.uuid() }),
      annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true },
    }, args => askDevice(deviceRoom, "cancel_reminder", args));
    return server;
  })(request, env, ctx);
}

const ownerField = '<label>Setup key <input name="secret" type="password" autocomplete="current-password" autocapitalize="off" spellcheck="false" required></label>';
const originPost = (request, origin) => request.headers.get("Origin") === origin && request.headers.get("Content-Type")?.startsWith("application/x-www-form-urlencoded");

// After the owner enters the setup key once, this browser is remembered for 30 days,
// so connecting another assistant doesn't need the key again. Rotating SETUP_SECRET
// invalidates every remembered browser.
const OWNER_COOKIE = "__Host-tockpin-owner", OWNER_DAYS = 30;
const PERMISSIONS = { "timers:read": "See active timers and whether your Mac is online",
  "timers:create": "Start reminders", "timers:cancel": "Cancel a reminder you choose" };
async function ownerMac(env, expiry) {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", encoder.encode(env.SETUP_SECRET), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", key, encoder.encode("tockpin.owner.v1:" + expiry)));
  return Array.from(mac, n => n.toString(16).padStart(2, "0")).join("");
}
async function ownerCookie(env) {
  const expiry = Date.now() + OWNER_DAYS * 86_400_000;
  return `${OWNER_COOKIE}=${expiry}.${await ownerMac(env, expiry)}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${OWNER_DAYS * 86_400}`;
}
async function ownerRemembered(request, env) {
  const match = request.headers.get("Cookie")?.match(/(?:^|;\s*)__Host-tockpin-owner=(\d{13})\.([a-f0-9]{64})(?:;|$)/);
  if (!match || Number(match[1]) <= Date.now() || !validSecret(env.SETUP_SECRET)) return false;
  return equalDigest(match[2], await ownerMac(env, match[1]));
}

async function ownerMatches(env, supplied) {
  return validSecret(supplied) && validSecret(env.SETUP_SECRET) &&
    equalDigest(await digest(supplied), await digest(env.SETUP_SECRET));
}

const defaultHandler = {
  async fetch(request, env) {
    const url = new URL(request.url), method = request.method;
    if (url.pathname === "/setup.css" && method === "GET") {
      return new Response(SETUP_CSS, {headers: {"Content-Type":"text/css; charset=utf-8", "X-Content-Type-Options":"nosniff", "Cache-Control":"no-cache"}});
    }
    if (!validSecret(env.SETUP_SECRET)) return html("<p>Configure the Worker secret SETUP_SECRET before use.</p>", 503);
    if (url.pathname === "/device/socket" && method === "GET") {
      const dest = new URL("/device", "https://tockpin.internal");
      return room(env).fetch(new Request(dest, request));
    }
    if (url.pathname === "/device/pair" && method === "POST") {
      const key = request.headers.get("Authorization")?.match(/^Bearer ([a-f0-9]{64})$/)?.[1];
      if (!(await ownerMatches(env, key))) return new Response(null, { status: 401, headers: HTTP });
      return room(env).fetch(subrequest("/pair-owner", {}));
    }
    if (url.pathname === "/device/exchange" && method === "POST") {
      if (!request.headers.get("Content-Type")?.startsWith("application/json") ||
          Number(request.headers.get("Content-Length")) > 512) return new Response(null, { status: 400 });
      let body;
      try { body = await request.json(); } catch { return new Response(null, { status: 400 }); }
      return room(env).fetch(subrequest("/exchange", { code: body?.code }));
    }
    if ((url.pathname === "/" || url.pathname === "/setup") && method === "GET") {
      return html(`<h1>Connect your Mac</h1><p>Link Tockpin to this server. Your timer history stays on your Mac.</p>
<form action="/setup" method="post">${ownerField}
<small>Use the setup key you saved when you configured this server.</small>
<button class="primary" name="action" value="pair">Prepare pairing</button>
<button class="secondary" name="action" value="revoke">Unpair current Mac</button></form>
<footer>Assistant URL · use after pairing your Mac<code>${escape(url.origin + "/mcp")}</code></footer>`);
    }
    if (url.pathname === "/setup" && method === "POST") {
      if (!originPost(request, url.origin)) return html("<p>Could not verify this form submission. Open the setup page again and retry.</p>", 403);
      const form = await request.formData();
      if (!(await ownerMatches(env, form.get("secret")))) return html("<h1>Key didn’t match</h1><p>Use the same setup key you saved for this server. No device was changed.</p><a href='/setup'>Back to setup</a>", 403);
      if (form.get("action") === "revoke") {
        await room(env).fetch(subrequest("/revoke", {}));
        return html("<p>Mac unpaired.</p>");
      }
      if (form.get("action") !== "pair") return html("<p>Invalid action.</p>", 400);
      const issued = await room(env).fetch(subrequest("/issue", {}));
      const { code } = await issued.json();
      const link = new URL("tockpin://pair");
      link.searchParams.set("server", url.origin);
      link.searchParams.set("code", code);
      return html(`<h1>Finish on your Mac</h1><p>Open Tockpin and choose <strong>Pair</strong>. This link expires in two minutes and can be used once.</p><a class="primary" href="${escape(link.toString())}">Open in Tockpin</a><footer>Pairing a new Mac replaces the previous connection. <a href="/setup">Start over</a></footer>`);
    }
    if (url.pathname === "/authorize") {
      try {
        const api = env.OAUTH_PROVIDER;
        if (method === "GET") {
          const pending = await api.parseAuthRequest(request);
          if (!pending.codeChallenge || pending.codeChallengeMethod !== "S256") return html("<p>This app must use S256 PKCE.</p>", 400);
          const callback = new URL(pending.redirectUri);
          if (callback.protocol !== "https:" && !(callback.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(callback.hostname))) {
            return html("<h1>Unsupported return address</h1><p>Restart the connection from an assistant with a secure callback.</p>", 400);
          }
          const detail = await api.describeConsent(pending);
          const label = detail.client?.clientName || pending.clientId;
          const { handle, headers } = await api.beginConsent(pending);
          const requested = pending.scope.filter(x => SCOPES.includes(x));
          const options = (requested.length ? requested : SCOPES).map(x =>
            `<label class="choice"><input type="checkbox" name="scope" value="${x}"${x !== "timers:cancel" || requested.includes(x) ? " checked" : ""}>${PERMISSIONS[x]}</label>`).join("");
          // Staying connected is not a choice the owner needs to make: without it the assistant silently disconnects later.
          const offline = pending.scope.includes("offline_access") ? '<input type="hidden" name="scope" value="offline_access">' : "";
          const owner = (await ownerRemembered(request, env))
            ? "<small>This browser is remembered as the owner of this server.</small>"
            : ownerField + "<small>Enter it once. This browser will remember you for 30 days.</small>";
          return html(`<h1>Allow ${escape(label)} to use Tockpin?</h1><p>After you allow, you return to <strong>${escape(callback.host)}</strong>.</p>
<form action="/authorize" method="post"><input type="hidden" name="handle" value="${escape(handle)}">${options}${offline}${owner}
<button class="primary" name="choice" value="approve">Allow</button><button class="secondary" name="choice" value="deny" formnovalidate>Deny</button></form>`, 200, headers, callback.origin);
        }
        if (method === "POST") {
          if (!originPost(request, url.origin)) return html("<p>Could not verify this form submission. Restart the connection from your assistant.</p>", 403);
          const form = await request.formData();
          const handle = form.get("handle");
          if (typeof handle !== "string") return html("<p>Invalid request.</p>", 400);
          if (form.get("choice") === "deny") {
            const denied = await api.denyConsent(request, handle);
            return new Response(null, {headers: denied.headers, status: 303});
          }
          if (form.get("choice") !== "approve" ||
              !((await ownerRemembered(request, env)) || (await ownerMatches(env, form.get("secret"))))) {
            return html("<p>Authorization not granted. Return to the app and try again.</p>", 403);
          }
          const selection = [...new Set(form.getAll("scope").filter(x => GRANTS.includes(x)))];
          if (!selection.some(x => SCOPES.includes(x))) return html("<p>Choose at least one permission.</p>", 400);
          const approved = await api.approveConsent(request, handle, { scope: selection });
          const scopes = approved.request.scope.filter(x => GRANTS.includes(x));
          const { redirectTo } = await api.completeAuthorization({
            userId: OWNER, request: approved.request, scope: scopes, metadata: {},
            props: { scopes, epoch: await digest(env.SETUP_SECRET) },
          });
          approved.headers.set("Location", redirectTo);
          approved.headers.set("Cache-Control", "no-store");
          approved.headers.set("Referrer-Policy", "no-referrer");
          approved.headers.append("Set-Cookie", await ownerCookie(env));
          return new Response(null, { headers: approved.headers, status: 303 });
        }
      } catch { return html("<p>Authorization session invalid or expired. Restart it from the app.</p>", 400); }
    }
    return new Response("Not found", { status: 404, headers: HTTP });
  },
};

const options = {
  authorizeEndpoint: "/authorize",
  tokenEndpoint: "/oauth/token",
  clientRegistrationEndpoint: "/oauth/register",
  scopesSupported: GRANTS,
  apiRoute: "/mcp",
  apiHandler: {
    async fetch(request, env, ctx) {
      if (!validSecret(env.SETUP_SECRET) ||
          !equalDigest(ctx.props?.epoch, await digest(env.SETUP_SECRET))) {
        return new Response("Authorization expired. Reconnect Tockpin.", { status: 401, headers: { ...HTTP, "WWW-Authenticate": "Bearer error=\"invalid_token\"" } });
      }
      return mcpHandler(request, env, ctx);
    },
  },
  defaultHandler,
};
export default {
  fetch(request, env, context) {
    const url = new URL(request.url);
    if (url.protocol !== "https:") return new Response("HTTPS required", {status: 400});
    return new OAuthProvider({ ...options,
      resourceMetadata: { resource: url.origin + "/mcp", authorization_servers: [url.origin] },
    }).fetch(request, env, context);
  },
};
