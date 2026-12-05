const scopeSet = new Set(["timers:read", "timers:create", "timers:cancel"]);
const ttl = 120_000;
const encoder = new TextEncoder();
const opaque = /^[a-f0-9]{64}$/;
const deviceID = opaque;
const publicKey = /^04[a-f0-9]{128}$/;
const sig = /^[a-f0-9]{128}$/;
const hex = bytes => Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
const unhex = s => Uint8Array.from(s.match(/../g), b => Number.parseInt(b, 16));
export const hash = async s => hex(new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(s))));
const random = () => hex(crypto.getRandomValues(new Uint8Array(32)));
const fail = s => { throw new Error(s); };

export const signedApproval = ({audience, id, client, challenge, scopes, expiresAt, key}) =>
  encoder.encode(JSON.stringify(["tockpin.hosted.approve.v1", audience, id, client, challenge, scopes, expiresAt, key]));
export const signedHeartbeat = ({audience, device, nonce, expiresAt}) =>
  encoder.encode(JSON.stringify(["tockpin.hosted.heartbeat.v1", audience, device, nonce, expiresAt]));
export const signedDisconnect = ({audience, device, nonce, expiresAt}) =>
  encoder.encode(JSON.stringify(["tockpin.hosted.disconnect.v1", audience, device, nonce, expiresAt]));

export async function verify(key, proof, transcript) {
  if (typeof key !== "string" || !publicKey.test(key) || typeof proof !== "string" || !sig.test(proof)) return false;
  try {
    const handle = await crypto.subtle.importKey("raw", unhex(key), {name:"ECDSA", namedCurve:"P-256"}, false, ["verify"]);
    return await crypto.subtle.verify({name:"ECDSA", hash:"SHA-256"}, handle, unhex(proof), transcript);
  } catch { return false; }
}

export class PilotPairing {
  #sessions = new Map();
  #devices = new Map();
  #grants = new Map();
  #pings = new Map();
  #clock;
  #audience;
  constructor(audience, clock = Date.now) {
    const server = new URL(audience);
    if (server.protocol !== "https:" || server.origin !== audience) fail("invalid_audience");
    this.#audience = audience;
    this.#clock = clock;
  }
  // Internal entry point: real HTTP wiring must validate the OAuth client's redirect,
  // state and PKCE via its OAuth provider and bind the browser before calling this.
  begin({client, scopes, verifierHash, key}) {
    this.#prune();
    if (typeof client !== "string" || !client.trim() || client.length > 160 ||
        !Array.isArray(scopes) || !scopes.length || scopes.length > scopeSet.size ||
        scopes.some(s => !scopeSet.has(s)) || typeof key !== "string" || !publicKey.test(key) || !opaque.test(verifierHash)) fail("invalid_request");
    if (this.#sessions.size >= 128) fail("busy");
    const id = random();
    const consent = {audience:this.#audience, id, client, challenge:random(), scopes:[...new Set(scopes)].sort(),
                     expiresAt:this.#clock() + ttl, key};
    this.#sessions.set(id, {consent, verifierHash});
    return structuredClone(consent);
  }
  async approve({id, key, proof}) {
    const session = this.#pending(id);
    if (session.approvedDevice) fail("already_approved");
    if (key !== session.consent.key || !(await verify(key, proof, signedApproval(session.consent)))) fail("invalid_proof");
    // Recheck after crypto yields. Two requests cannot consume the same approval.
    const device = await hash(this.#audience + ":" + key);
    if (this.#pending(id) !== session || session.approvedDevice) fail("already_approved");
    session.approvedDevice = {device, key};
    return {approved:true};
  }
  async redeem({id, verifier}) {
    if (typeof verifier !== "string" || !opaque.test(verifier)) fail("invalid_verifier");
    const expected = await hash(verifier);
    const session = this.#pending(id);
    if (session.verifierHash !== expected) fail("invalid_verifier");
    if (!session.approvedDevice) fail("approval_required");
    const token = random();
    const tokenHash = await hash(token);
    if (this.#pending(id) !== session) fail("not_pending");
    const {device, key} = session.approvedDevice;
    this.#sessions.delete(id);
    if (!this.#devices.has(device)) this.#devices.set(device, {key, lastSeen:null});
    this.#grants.set(tokenHash, {device, scopes:session.consent.scopes});
    return {token, device};
  }
  async authorize(token, requestedDevice, scope) {
    if (typeof token !== "string" || !opaque.test(token)) fail("unauthorized");
    const grant = this.#grants.get(await hash(token));
    if (!grant || grant.device !== requestedDevice || !grant.scopes.includes(scope) || !this.#devices.has(grant.device)) fail("unauthorized");
    return {device:grant.device};
  }
  issueHeartbeat(device) { return this.#issueChallenge(device, "heartbeat"); }
  issueDisconnect(device) { return this.#issueChallenge(device, "disconnect"); }
  #issueChallenge(device, purpose) {
    this.#prune();
    if (typeof device !== "string" || !deviceID.test(device) || !this.#devices.has(device)) fail("unauthorized");
    if ([...this.#pings.values()].filter(c => c.device === device).length >= 4) fail("busy");
    const c = {audience:this.#audience, device, purpose, nonce:random(), expiresAt:this.#clock() + 15_000};
    this.#pings.set(c.nonce, c);
    return {...c};
  }
  async heartbeat(input) {
    await this.#prove(input, "heartbeat", signedHeartbeat, row => { row.lastSeen = this.#clock(); });
    return {ok:true};
  }
  async disconnect(input) {
    await this.#prove(input, "disconnect", signedDisconnect, () => {
      this.#devices.delete(input.device);
      for (const [id,g] of this.#grants) if (g.device === input.device) this.#grants.delete(id);
      for (const [id,c] of this.#pings) if (c.device === input.device) this.#pings.delete(id);
      for (const [id,s] of this.#sessions) if (s.approvedDevice?.device === input.device) this.#sessions.delete(id);
    });
    return {ok:true};
  }
  async #prove({device, nonce, proof}, purpose, transcript, accept) {
    const error = "invalid_" + purpose;
    const c = this.#pings.get(nonce), row = this.#devices.get(device);
    if (!c || c.purpose !== purpose || c.device !== device || !row || this.#clock() >= c.expiresAt ||
        !(await verify(row.key, proof, transcript(c)))) fail(error);
    if (this.#pings.get(nonce) !== c || this.#devices.get(device) !== row ||
        this.#clock() >= c.expiresAt) fail(error);
    this.#pings.delete(nonce);
    accept(row);
  }
  // Admin-only in future HTTP wiring. This method emits counters, not a device list.
  stats() {
    const now = this.#clock();
    return {paired:this.#devices.size, online:[...this.#devices.values()].filter(d =>
      d.lastSeen !== null && now - d.lastSeen < 90_000).length};
  }
  #pending(id) {
    const s = this.#sessions.get(id);
    if (!s || this.#clock() >= s.consent.expiresAt) fail("not_pending");
    return s;
  }
  #prune() {
    const now = this.#clock();
    for (const [id,s] of this.#sessions) if (s.consent.expiresAt <= now) this.#sessions.delete(id);
    for (const [id,c] of this.#pings) if (c.expiresAt <= now) this.#pings.delete(id);
  }
}
