import {validSecret} from "../RemoteMCP/src/pairing.mjs";
import {client} from "./assistants.mjs";

// The OAuth library expects one Workers KV namespace. This stands in for it and keeps each person's
// records in their own Durable Object instead, next to the connection they belong to. That way:
// - removing a connection removes its tokens at once, everywhere (KV can take a minute or more);
// - each person's records are strongly consistent and scale with the number of connections.
// `browser` is the enrollment that the current browser holds, which owns the consent being shown.
export class OAuthStore {
  #env; #room; #browser; #request;
  constructor(env,room,{browser,request=false}={}) {
    this.#env = env; this.#room = room; this.#browser = browser; this.#request = request;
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
    if (!(await this.#owner(key)?.oauthPut(key,value,expiresAt,metadata))) throw new Error("No open connection for this record");
  }

  async delete(key) { await this.#owner(key)?.oauthDelete(key); }

  async list({prefix=""}={}) {
    return {keys:await this.#owner(prefix)?.oauthList(prefix) ?? [],list_complete:true,cacheStatus:null};
  }
}
