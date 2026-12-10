# Hosted Tockpin service

This Worker is the default way to connect ChatGPT or Claude to Tockpin. People click **Connect…** in Tockpin, add the link in their assistant, and approve the request on their Mac. They need no account, no server and no setup key. Timer history stays on the Mac; the service only relays the commands they allow.

## Deploy

1. Build the Worker: `cd RemoteMCP && npm ci`, then `node ../HostedPilot/build-worker.mjs`.
2. Copy `wrangler.example.jsonc` to `wrangler.jsonc` and fill in your domain and a new KV namespace ID.
3. Deploy with `npx wrangler deploy -c HostedPilot/wrangler.jsonc` from the repository root, after checking that Wrangler points at the intended Cloudflare account.
4. Put the same origin in the app's `Info.plist` under `TockpinHostedOrigin`, then build the app.

`PILOT_INVITE` is optional. Leave it unset for public use. Set it as a Worker secret to limit the service to builds that carry the matching invite in `HostedPilotConfig.plist`.

`PILOT_CALLBACKS` lists the assistants' OAuth callbacks the service accepts. Only ChatGPT and Claude callbacks are recognised.

`npm test` in `RemoteMCP` does not cover this folder. Run `node --test pilot.test.mjs test/*.test.mjs` here after installing `RemoteMCP`.
