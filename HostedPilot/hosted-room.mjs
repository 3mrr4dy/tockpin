import {DeviceRoom} from "../RemoteMCP/src/device-room.mjs";
import {digest, equalDigest, randomSecret, validSecret} from "../RemoteMCP/src/pairing.mjs";
import {hash, signedApproval, verify} from "./pairing.mjs";

const WAIT = 10 * 60_000, CONSENT = 120_000;
const unavailable = () => new Response(null,{status:403});
const validKey = key => typeof key === "string" && /^04[a-f0-9]{128}$/.test(key);
const body = data => Response.json(data,{headers:{"Cache-Control":"no-store"}});

export class HostedEnrollment extends DeviceRoom {
  async fetch(req) {
    const path = new URL(req.url).pathname;
    const st = this.ctx.storage;
    if (path === "/device") return super.fetch(req);
    if (path === "/grant-status") {
      const row = await st.get("enrollment");
      return new Response(null,{status:row?.phase === "linked" ? 204 : 401});
    }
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
    if (!row) return unavailable();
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
    if (path === "/assistant-seen") {
      return await st.transaction(async tx => {
        const latest = await tx.get("enrollment");
        if (latest?.phase !== "linked") return unavailable();
        if (!latest.assistantConnected) await tx.put("enrollment",{...latest,assistantConnected:true});
        return new Response(null,{status:204});
      });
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
      await st.transaction(async tx => { await tx.delete("enrollment"); await tx.delete("device"); });
      this.closeDevice("Connection removed");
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
          await tx.deleteAlarm();
        } else {
          await tx.delete("enrollment");
        }
        return true;
      });
      return finished ? body({approved:row.phase === "approved",scopes:row.consent.scopes}) : unavailable();
    }
    return new Response(null,{status:404});
  }

  async alarm() {
    await this.ctx.storage.transaction(async tx => {
      const row = await tx.get("enrollment");
      if (row && row.phase !== "linked" && row.expiry <= Date.now()) {
        await tx.delete("enrollment");
        await tx.delete("device");
      }
    });
  }
}
