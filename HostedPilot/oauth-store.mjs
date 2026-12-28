import {validSecret} from "../RemoteMCP/src/pairing.mjs";
import {client} from "./assistants.mjs";

/** The connection ended while its records were being saved. */
export class ConnectionEnded extends Error {}

// The OAuth library expects one Workers KV namespace. This stands in for it and keeps each person's
// records in their own Durable Object instead, next to the connection they belong to. That way:
// - removing a connection removes its tokens at once, everywhere (KV can take a minute or more);
// - each person's records are strongly consistent and scale with the number of connections.
// `browser` is the enrollment that the current browser holds, which owns the consent being shown.
export class OAuthStore {
  #env; #room; #browser; #request; #exchange; #held = [];
  constructor(env,room,{browser,request=false,exchange=false}={}) {
    this.#env = env; this.#room = room; this.#browser = browser; this.#request = request; this.#exchange = exchange;
  }

  #owner(key) {
    const [kind,user] = key.split(":");
    const id = kind === "transaction" ? this.#browser : ["grant","token"].includes(kind) ? user : undefined;
    return validSecret(id) ? this.#room(this.#env,id) : null;
  }

  async get(key,options) {
    if (key.startsWith("client:")) return client(this.#env,key.slice(7));
    const text = await this.#owner(key)?.oauthGet(key,this.#request) ?? null;
    return text !== null && (options === "json" || options?.type === "json") ? JSON.parse(text) : text;
  }

  async put(key,value,{expirationTtl,expiration,metadata}={}) {
    const expiresAt = expiration ? expiration * 1000 : Date.now() + expirationTtl * 1000;
    this.#held.push({key,value,metadata,expiresAt});
    // A token exchange writes the grant and then its token. Saving both at once means a failure in
    // between can't use up a code or refresh token without handing out its successor.
    if (!(this.#exchange && key.startsWith("grant:"))) await this.flush();
  }

  async flush() {
    const entries = this.#held;
    if (!entries.length) return;
    this.#held = [];
    if (!(await this.#owner(entries[0].key)?.oauthPut(entries))) throw new ConnectionEnded();
  }

  async delete(key) { await this.#owner(key)?.oauthDelete(key); }

  async list({prefix=""}={}) {
    return {keys:await this.#owner(prefix)?.oauthList(prefix) ?? [],list_complete:true,cacheStatus:null};
  }
}
