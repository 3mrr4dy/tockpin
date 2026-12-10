export const setupStyle = `
:root{color-scheme:light dark;font:15px/1.55 system-ui,-apple-system,sans-serif;--fg:#242329;--muted:#62616a;--bg:#f5f5f7;--card:#fff;--line:#dfdfe6;--accent:#28272e;--action:#fff;--focus:#bf591e}
@media(prefers-color-scheme:dark){:root{--fg:#f8f7fa;--muted:#b0aeb8;--bg:#1a191e;--card:#232228;--line:#3b3a43;--accent:#efedf4;--action:#222127;--focus:#f3a16a}}
*{box-sizing:border-box}body{margin:0;padding:clamp(24px,7vw,72px) 18px;background:var(--bg);color:var(--fg)}main{width:min(100%,530px);margin:auto;background:var(--card);border:1px solid var(--line);border-radius:22px;padding:clamp(22px,5vw,36px)}[hidden]{display:none!important}
.brand{display:flex;align-items:center;gap:9px;margin-bottom:20px;font-weight:680}.brand img{width:42px;height:42px;margin-left:-5px}h1{font-size:clamp(25px,5vw,32px);line-height:1.15;letter-spacing:-.025em;margin:0 0 12px}p{margin:0 0 16px;color:var(--muted)}ol{padding:0;list-style:none;counter-reset:steps;margin:20px 0}li{display:flex;flex-wrap:wrap;column-gap:12px;counter-increment:steps;margin:0 0 16px}li::before{content:counter(steps);display:grid;place-items:center;border:1px solid var(--line);height:24px;width:24px;border-radius:50%;font-size:12px;color:var(--muted);flex:none}li span{flex:1} .link{display:flex;align-items:center;gap:10px;flex-wrap:wrap;background:var(--bg);border:1px solid var(--line);border-radius:10px;padding:8px;margin:0 0 16px}input{background:none;border:0;color:var(--fg);font:13px ui-monospace,monospace;flex:1;min-width:185px;padding:7px 6px}a,button{font:inherit;cursor:pointer;border-radius:9px;font-weight:620}button{color:var(--fg);background:var(--card);border:1px solid var(--line);padding:7px 12px}a.primary{display:inline-block;text-decoration:none;background:var(--accent);color:var(--action);padding:9px 15px}.hint,footer{font-size:13px;color:var(--muted)}footer{margin-top:22px;padding-top:15px;border-top:1px solid var(--line)}button:focus-visible,a:focus-visible,input:focus-visible{outline:2px solid var(--focus);outline-offset:3px}#wait-hint{min-height:1.6em}
`;

export const setupScript = `(() => {
  const byId = id => document.getElementById(id);
  const ready = byId("next"), message = byId("pair-message");
  if (ready) {
    byId("copy")?.addEventListener("click", async () => {
      const endpoint = byId("mcp-url"), button = byId("copy"), feedback = byId("copy-state");
      try { await navigator.clipboard.writeText(endpoint.value); button.textContent = "Copied"; feedback.textContent = "Server link copied."; }
      catch { endpoint.focus(); endpoint.select(); feedback.textContent = "Press Command+C to copy the selected link."; }
    });
    const parts = location.hash.slice(1).split(".");
    if (parts.length === 2) {
      history.replaceState(null, "", location.pathname);
      (async () => {
        const response = await fetch("/pair/browser", {method:"POST", headers:{"content-type":"application/json"},
          body:JSON.stringify({id:parts[0],claim:parts[1]})});
        if (!response.ok) throw new Error();
        ready.hidden = false;
        message.hidden = true;
      })().catch(() => { message.textContent = "This setup session is no longer available. Start again from Tockpin on your Mac."; });
    }
  }
  const approval = byId("approval");
  if (!approval) return;
  const hint = byId("wait-hint");
  const fields = Object.fromEntries(new FormData(approval));
  const deadline = Date.now() + 120000;
  let timer, inFlight = false, stopped = false;
  async function poll() {
    if (stopped || inFlight) return;
    clearTimeout(timer);
    if (Date.now() >= deadline) {
      stopped = true; hint.textContent = "Setup timed out. Start again from Tockpin on your Mac."; return;
    }
    inFlight = true;
    try {
      const result = await fetch("/authorize/status", {method:"POST", headers:{"content-type":"application/json"},
        body:JSON.stringify(fields), cache:"no-store"});
      if (result.status === 204) {
        stopped = true;
        hint.textContent = "Returning to " + (approval.dataset?.assistant || "your assistant") + "…";
        approval.requestSubmit();
        return;
      }
      if (result.status === 410 || result.status === 403) {
        stopped = true; hint.textContent = "This request expired. Start again from Tockpin."; return;
      }
    } catch {}
    finally { inFlight = false; }
    if (!stopped) timer = setTimeout(poll, 1400);
  }
  document.addEventListener("visibilitychange", () => { if (!document.hidden) poll(); });
  window.addEventListener("pageshow", poll);
  poll();
})();`;
