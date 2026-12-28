import {DeviceRoom} from "../RemoteMCP/src/device-room.mjs";
import {digest, equalDigest, randomSecret, validSecret} from "../RemoteMCP/src/pairing.mjs";
import {hash, signedApproval, verify} from "./pairing.mjs";
import {log} from "./log.mjs";

const WAIT = 10 * 60_000, CONSENT = 120_000;
// The assistant has 10 minutes to trade its code for a token. Look again shortly after.
const FIRST_USE = 11 * 60_000;
// OAuth records live in one stored value, so a change is one written row and nothing piles up.
const RECORDS = "oauth", MAX_RECORDS = 12;
const unavailable = () => new Response(null,{status:403});
const validKey = key => typeof key === "string" && /^04[a-f0-9]{128}$/.test(key);
const body = data => Response.json(data,{headers:{"Cache-Control":"no-store"}});

export class HostedEnrollment extends DeviceRoom {
  async fetch(req) {
    const path = new URL(req.url).pathname;
    const st = this.ctx.storage;
    if (path === "/device") return super.fetch(req);
    if (path === "/command") {
      if ((await st.get("enrollment"))?.phase !== "linked") return unavailable();
      return super.fetch(req);
    }
    if (req.method !== "POST") return new Response(null,{status:404});
    const input = await req.json().catch(() => null);
    if (!input) return unavailable();
    if (path === "/start") {
      if (!validKey(input.key) || !validSecret(input.claimHash) || !validSecret(input.pollHash) ||
          input.claimHash === input.pollHash) return unavailable();
      const accepted = await st.transaction(async tx => {
        if (await tx.get("enrollment")) return false;
        const expiry = Date.now() + WAIT;
        await tx.put("enrollment",{key:input.key, claimHash:input.claimHash, pollHash:input.pollHash, expiry, phase:"start"});
        await tx.setAlarm(expiry);
        return true;
      });
      return accepted ? body({ok:true}) : unavailable();
    }
    if (path === "/attach") {
      if (!validSecret(input.claim) || !validSecret(input.handleHash) || !validSecret(input.requestHash) ||
          typeof input.handle !== "string" || input.handle.length > 1024 || await hash(input.handle) !== input.handleHash) return unavailable();
      const claimHash = await hash(input.claim);
      const accepted = await st.transaction(async tx => {
        const row = await tx.get("enrollment");
        if (row?.phase !== "start" || row.expiry <= Date.now() || row.claimHash !== claimHash) return false;
        const expiry = Date.now() + CONSENT;
        const consent = {audience:input.audience,id:input.id,client:input.client,challenge:randomSecret(),
          scopes:input.scopes,expiresAt:expiry,key:row.key};
        await tx.put("enrollment",{pollHash:row.pollHash,claimHash,expiry,phase:"pending",consent,
          handleHash:input.handleHash,handle:input.handle,requestHash:input.requestHash,oauthClientID:input.oauthClientID});
        await tx.setAlarm(expiry);
        return true;
      });
      return accepted ? body({ok:true}) : unavailable();
    }
    const row = await st.get("enrollment");
    // Leaving a connection that already ended has succeeded.
    if (!row) return path === "/revoke" && validSecret(input.token) ? body({ok:true}) : unavailable();
    if (path === "/resume") {
      if (row.expiry <= Date.now() || !validSecret(input.claim) || row.claimHash !== await hash(input.claim)) return unavailable();
      if (row.phase === "start") return new Response(null,{status:404});
      if (!["pending","approved","denied"].includes(row.phase) ||
          row.oauthClientID !== input.oauthClientID || row.requestHash !== input.requestHash || !row.handle) return unavailable();
      return body({handle:row.handle});
    }
    if (path === "/browser-ready") {
      if (row.expiry <= Date.now() || row.phase !== "start" || !validSecret(input.claim) ||
          row.claimHash !== await hash(input.claim)) return unavailable();
      return body({ready:true});
    }
    if (path === "/state") {
      if (!validSecret(input.token) || !equalDigest(await digest(input.token),await st.get("device"))) return unavailable();
      return body({assistantConnected:row.phase === "linked" && row.assistantConnected === true});
    }
    if (path === "/finish-status") {
      if (!validSecret(input.handleHash) || row.handleHash !== input.handleHash ||
          row.oauthClientID !== input.oauthClientID) return unavailable();
      if (row.expiry <= Date.now()) return new Response(null,{status:410});
      return new Response(null,{status:["approved","denied"].includes(row.phase) ? 204 : 202});
    }
    if (path === "/revoke") {
      if (!validSecret(input.token) || !equalDigest(await digest(input.token),await st.get("device"))) return unavailable();
      await this.end("mac");
      return body({ok:true});
    }
    if (row.expiry <= Date.now()) return unavailable();
    if (path === "/poll" || path === "/decision") {
      if (!validSecret(input.poll) || row.pollHash !== await hash(input.poll) || row.phase !== "pending") return unavailable();
      if (path === "/poll") return body({consent:row.consent});
      if (typeof input.approve !== "boolean") return unavailable();
      if (input.approve && !(await verify(row.consent.key,input.proof,signedApproval(row.consent)))) return unavailable();
      const token = randomSecret(), tokenHash = await digest(token);
      const recorded = await st.transaction(async tx => {
        const current = await tx.get("enrollment");
        if (current?.phase !== "pending" || current.handleHash !== row.handleHash || current.expiry <= Date.now()) return false;
        await tx.put("enrollment",{...row,phase:input.approve ? "approved" : "denied"});
        if (input.approve) await tx.put("device",tokenHash);
        return true;
      });
      return recorded ? body(input.approve ? {token} : {ok:true}) : unavailable();
    }
    if (path === "/finish") {
      if (!validSecret(input.handleHash) || row.handleHash !== input.handleHash ||
          row.oauthClientID !== input.oauthClientID || !["approved","denied"].includes(row.phase)) return unavailable();
      const finished = await st.transaction(async tx => {
        const current = await tx.get("enrollment");
        if (current?.phase !== row.phase || current.handleHash !== row.handleHash || current.expiry <= Date.now()) return false;
        if (current.phase === "approved") {
          await tx.put("enrollment",{phase:"linked"});
          await tx.setAlarm(Date.now() + FIRST_USE);
        }
        return true;
      });
      // Declined: the consent record is still needed to answer the assistant, so the alarm cleans up.
      if (finished) log(row.phase === "approved" ? "linked" : "declined",{client:row.consent.client});
      return finished ? body({approved:row.phase === "approved",scopes:row.consent.scopes}) : unavailable();
    }
    return new Response(null,{status:404});
  }

  // Storage for the OAuth library, reached only through OAuthStore.
  async #records() {
    const all = await this.ctx.storage.get(RECORDS) ?? {}, now = Date.now();
    return Object.fromEntries(Object.entries(all).filter(([,r])=>r.expiresAt > now));
  }

  async oauthGet(key,request) {
    const record = (await this.#records())[key];
    if (!record) return null;
    if (request && key.startsWith("token:")) await this.#assistantSeen();
    return record.value;
  }

  async #assistantSeen() {
    const row = await this.ctx.storage.get("enrollment");
    if (row?.phase === "linked" && !row.assistantConnected) {
      await this.ctx.storage.put("enrollment",{...row,assistantConnected:true});
      log("assistant_connected");
    }
  }

  async oauthPut(entries) {
    const row = await this.ctx.storage.get("enrollment");
    // A consent belongs to an open request, a grant or token to an approved one.
    const open = key => key.startsWith("transaction:") ? row?.expiry > Date.now() : row?.phase === "linked";
    // Everything stored here has an end. A record without one is refused.
    if (!entries.every(({key,expiresAt})=>open(key) && expiresAt > Date.now())) return false;
    const records = await this.#records();
    for (const {key,...record} of entries) records[key] = record;
    const tokens = Object.keys(records).filter(k=>!k.startsWith("grant:")).sort((a,b)=>records[a].expiresAt - records[b].expiresAt);
    for (const old of tokens.slice(0,Math.max(0,tokens.length - MAX_RECORDS))) delete records[old];
    await this.ctx.storage.put(RECORDS,records);
    return true;
  }

  async oauthDelete(key) {
    const records = await this.#records();
    if (!records[key]) return;
    delete records[key];
    // Without a grant nothing can reach this Mac again: the assistant removed the connection.
    if (key.startsWith("grant:") && !Object.keys(records).some(k=>k.startsWith("grant:"))) return this.end("assistant");
    await this.ctx.storage.put(RECORDS,records);
  }

  async oauthList(prefix) {
    return Object.entries(await this.#records()).filter(([name])=>name.startsWith(prefix))
      .map(([name,r])=>({name,metadata:r.metadata,expiration:Math.floor(r.expiresAt / 1000)}));
  }

  /** Forget everything about this connection. An object with no storage costs nothing and stops existing. */
  async end(by) {
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.deleteAll();
    this.closeDevice("Connection removed");
    log("connection_ended",{by});
  }

  /** Lets /health prove that connections can start, not only that the Worker answers. */
  ping() { return true; }

  async alarm() {
    const row = await this.ctx.storage.get("enrollment"), now = Date.now();
    let until = row?.expiry ?? 0;
    if (row?.phase === "linked") {
      // A linked connection lasts as long as its grant, which every token refresh extends.
      const grants = Object.entries(await this.#records()).filter(([name])=>name.startsWith("grant:"));
      until = Math.max(0,...grants.map(([,r])=>r.expiresAt));
    }
    if (until > now) return this.ctx.storage.setAlarm(until);
    return this.end(row?.phase === "linked" ? "unused" : "timeout");
  }
}
