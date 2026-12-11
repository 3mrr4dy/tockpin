# Tockpin Remote MCP

This folder is the maintained source of the optional Tockpin Remote MCP Worker. Make changes here, and deploy from here.

Tockpin works offline without this optional companion. Each self-hosted installation connects one owner and one Mac. It is independent of any official Tockpin service. The tools are create reminder, read active timers, check Mac status, and cancel a specific reminder. Read, create, and cancel permissions are granted separately. Cancel changes only the selected Tockpin reminder, not tasks, history, or Apple Reminders.

## Deploy on your Cloudflare account

The Worker, its OAuth KV, and its SQLite-backed device relay are configured in `cloudflare.config.ts`. Use Node.js 24 or newer to build. No account or domain is hard-coded.

For the public template, link to this folder/repository from a **Deploy to Cloudflare** button after pushing it to your chosen Git host. Do not point people at a dummy repo. Verify the dashboard's build with this configuration before enabling general self-serve distribution. A CLI fallback for maintainers is `npm ci`, then `npx cf deploy` while authenticated to the intended account; verify the target account before deploying.

Set `SETUP_SECRET` in the Worker dashboard as a **Secret**, not a plain variable or repository file. Use 32 random bytes encoded as 64 lowercase hex characters (for example, a password manager with an appropriate generator or `openssl rand -hex 32`). Store it in your password manager. Never put it in a URL or chat. The service refuses device setup and tool access without a valid secret. Enter the key on this deployment's own HTTPS pages only. Rotating the secret invalidates existing assistant grants; unpair the device separately if you also want to revoke that Mac.

## Pair and use

1. If you are deploying a new server, open **Tockpin → Settings → Assistants → Advanced · use your own server → Connect to My Server… → Setting up a new server?**, then use **Generate & Copy Setup Key**. Paste that key into the Cloudflare deployment secret field for `SETUP_SECRET`. This requires no local Node installation, command, or repo edit when the deploy template is available. The public deploy template still needs an authorized public repository and a dashboard dry run.
2. In Tockpin, enter your Worker address and setup key, then click **Connect This Mac**. The app sends the key only to that HTTPS origin and keeps only its separate device credential in Keychain. Pairing another Mac replaces the current one. Servers deployed before key pairing need to be redeployed.
3. When the Mac shows **Connected**, use **Copy MCP Link** and add it in your assistant. On the approval page, choose the permissions you want and enter the setup key. That browser then remembers you for 30 days, so connecting another assistant doesn’t ask for the key again. Existing clients need fresh consent to get the optional cancellation permission.
4. Try checking Mac status first. No commands queue offline; an unconfirmed write is not permission to retry. Confirm by reading active timers or checking Tockpin on the Mac.
5. **Disconnect** removes the local credential. **Unpair current Mac** on the server setup page revokes it remotely.

The server does not mirror the reminder ledger. Reminder titles pass through the relay while an action is in flight. List results contain only active timers. Do not enable request-body logging.

## Verification

`npm test` runs the command/pairing tests and a sandboxed OAuth–MCP integration against Miniflare with a test socket. It does not contact a production Cloudflare account. A real hosted deployment and pairing with the signed Mac app remain separate verification steps.
