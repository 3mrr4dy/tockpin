// Internal storage adapter for one Mac-initiated hosted enrollment. No public
// route is registered here. The OAuth adapter must first validate registration,
// exact callback, resource and S256; never pass raw request fields as a grant.
import { hash } from "./pairing.mjs";
const ttlMs = 120_000;
const opaque = /^[a-f0-9]{64}$/;
const p256 = /^04[a-f0-9]{128}$/;
const digest = value => typeof value === "string" && opaque.test(value);
const freshness = (row, now) => row && now < row.expiresAt;
const validString = (v, max) => typeof v === "string" && v.length > 0 && v.length <= max;

export class Rendezvous {
  constructor(storage, now = Date.now) {
    this.storage = storage;
    this.now = now;
  }

  async start({key, browserClaimHash, macPollHash}) {
    if (typeof key !== "string" || !p256.test(key) || !digest(browserClaimHash) ||
        !digest(macPollHash) || macPollHash === browserClaimHash) return null;
    return this.storage.transaction(async tx => {
      if (await tx.get("enrollment")) return null;
      const expiresAt = this.now() + ttlMs;
      await tx.put("enrollment", {key, browserClaimHash, macPollHash, expiresAt, phase:"new"});
      return {expiresAt};
    });
  }

  // Call only after the OAuth library has validated the client and redirect.
  // Store only a hash of the server-generated consent handle, not the OAuth
  // callback query, PKCE verifier, state or reminder contents.
  async bindBrowser({browserClaim, validatedClientID, consentHandleHash}) {
    if (!digest(browserClaim) || !digest(consentHandleHash) || !validString(validatedClientID, 200)) return false;
    const claimHash = await hash(browserClaim);
    return this.storage.transaction(async tx => {
      const row = await tx.get("enrollment");
      if (!freshness(row, this.now()) || row.phase !== "new" || row.browserClaimHash !== claimHash) return false;
      const {key, macPollHash, expiresAt} = row;
      await tx.put("enrollment", {key, macPollHash, expiresAt, phase:"consent", validatedClientID, consentHandleHash});
      return true;
    });
  }

  async poll(macPoll) {
    if (!digest(macPoll)) return null;
    const macPollHash = await hash(macPoll);
    const row = await this.storage.get("enrollment");
    if (!freshness(row, this.now()) || row.macPollHash !== macPollHash || row.phase !== "consent") return null;
    return {key:row.key, clientID:row.validatedClientID, consentHandleHash:row.consentHandleHash, expiresAt:row.expiresAt};
  }

  // Internal only. The calling OAuth adapter must verify the signed approval
  // against the enrolled key and the pinned OAuth transaction before calling.
  async consumeApproved({key, clientID, consentHandle}) {
    if (!digest(consentHandle)) return false;
    const handleHash = await hash(consentHandle);
    return this.storage.transaction(async tx => {
      const row = await tx.get("enrollment");
      if (!freshness(row, this.now()) || row.phase !== "consent" ||
          row.key !== key || row.validatedClientID !== clientID || row.consentHandleHash !== handleHash) return false;
      await tx.put("enrollment", {phase:"used", expiresAt:row.expiresAt});
      return true;
    });
  }
}
