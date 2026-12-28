# Hosted Tockpin service

This Worker is the default way to connect ChatGPT or Claude to Tockpin. People click **Connect…** in Tockpin, add the link in their assistant, and approve the request on their Mac. They need no account, no server and no setup key. Timer history stays on the Mac; the service only relays the commands they allow.

## How it works

Each connection is one Durable Object, named by a random ID. It holds the Mac's WebSocket and everything the service knows about that connection. The OAuth library's records live there too (`oauth-store.mjs`), so removing a connection on the Mac or in the assistant ends its tokens at once.

Client registration stores nothing. The service only accepts ChatGPT and Claude, so the client ID names the assistant and the record is rebuilt from it (`assistants.mjs`).

## What it keeps

| Data | How long |
| --- | --- |
| An unfinished request: hashes, the Mac's one-time public key, the assistant's name and the permissions asked for | Up to 10 minutes |
| A connection: a hash of the Mac's token, and the assistant's grant and tokens (stored as hashes, with encrypted properties) | Until it is removed, or 90 days after the assistant last renewed its access |
| Reminder titles and times | Never stored. They pass through while a command is answered |
| Event logs: what happened, with no IDs, addresses or titles | As long as Workers Logs keeps them |

## Limits

- 6 new connections a minute per network (an IPv4 address or an IPv6 /56), per Cloudflare location.
- 30 tool calls a minute and 30 token renewals a minute per connection.
- A command waits 5 seconds for the Mac. Nothing is queued for a Mac that is offline.

Cloudflare's rate limits are approximate. Put the service on its own domain to add firewall rules in front of it: `workers.dev` addresses can't have them.

## Capacity

Cloudflare's prices and limits as published in December 2026. The free allowances are per account and per day, so other Workers on the same account share them.

| Action | Worker requests | Durable Object requests | Rows written |
| --- | --- | --- | --- |
| Assistant uses one tool, with its usual opening requests | about 4 | about 5 | 0 |
| Assistant renews its access | 1 | 2 | 1 |
| Mac reconnects | 1 | 1 | 0 |
| New connection finished within a minute | about 60, mostly polling | about 60 | up to 16 |

For a person who uses it 5 times a day on a Mac that reconnects 10 times, that is about 35 Worker requests and 45 Durable Object requests a day. The free plan's 100,000 a day then carries roughly 2,000 daily users. The first limit reached is Durable Object requests.

On the paid plan ($5 a month) the same use costs about $8 a month for 10,000 daily users and about $90 for 100,000.

## Deploy

1. Build the Worker: `cd RemoteMCP && npm ci`, then `node ../HostedPilot/build-worker.mjs`.
2. Copy `wrangler.example.jsonc` to `wrangler.jsonc` and fill in your domain.
3. Deploy with `npx wrangler deploy -c HostedPilot/wrangler.jsonc` from the repository root, after checking that Wrangler points at the intended Cloudflare account.
4. Put the same origin in the app's `Info.plist` under `TockpinHostedOrigin`, then build the app.

`.github/workflows/deploy-hosted.yml` does this for the live service, only when someone starts it. The live service is closed for now: `workers_dev` is `false` in `wrangler.jsonc`. To reopen it, set that to `true` and start the workflow.

`PILOT_INVITE` is optional. Leave it unset for public use. Set it as a Worker secret to limit the service to builds that carry the matching invite in `HostedPilotConfig.plist`.

`PILOT_CALLBACKS` lists the assistants' OAuth callbacks the service accepts. Only ChatGPT and Claude callbacks are recognised.

## Watch it

- `GET /health` starts a Durable Object, so it fails when connections can't be served. Point an uptime monitor at it.
- Workers Logs holds one JSON line per event: `start`, `linked`, `declined`, `assistant_connected`, `connection_ended` (by `mac`, `assistant`, `unused` or `timeout`), `start_limited`, `call_limited`, `refresh_limited`, `registration_refused`, `authorize_refused`, `authorize_failed`, `oauth_error` and `unavailable`.
- Cloudflare doesn't announce that a free daily limit is close. `unavailable` lines and a failing `/health` are the sign.

## Test

`npm test` in `RemoteMCP` does not cover this folder. Run `node --test test/*.test.mjs` here after installing `RemoteMCP`.
