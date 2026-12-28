# Connecting ChatGPT or Claude

The code for this is in the app and tested, but this version doesn't offer it. `TockpinAssistants` in `Info.plist` is `false`, so the app:

- shows no **Assistants** tab and no mention of connecting an assistant
- opens no connection to a hosted or self-hosted service, and reads no connection key from the Keychain
- doesn't register `tockpin://` links, and leaves the service's address out of the built app

## Offering it again

1. Set `TockpinAssistants` to `true` in `Info.plist` and check that `TockpinHostedOrigin` is the service's address.
2. Start the service. Its deploy workflow only runs by hand.
3. Put the text below back in `README.md`, and mention it in the release notes.

### README: how to connect

> This is optional. Once connected, you can ask ChatGPT or Claude to start a reminder, list your running timers or cancel one.
>
> 1. Open **Settings → Assistants** and click **Connect ChatGPT** or **Connect Claude**. Tockpin copies a link and opens your browser.
> 2. In the assistant, add a custom connector with that link.
> 3. Approve the request that appears on your Mac.
>
> You don't need a Tockpin account, but your ChatGPT or Claude account has to allow custom connectors. Requests only arrive while Tockpin is running. **Disconnect** is in the same place.

### README: privacy

> **A connected assistant.** Only if you connect one, Tockpin keeps a link open to its [connection service](../HostedPilot/README.md). What you ask for passes through it, including the titles of reminders you start or list that way. The service doesn't store them, and your history isn't sent.

### README: uninstall

> If you connected an assistant, open **Settings → Assistants** and click **Disconnect**. This also removes its key from your Keychain. Then remove Tockpin in ChatGPT or Claude.

To use your own service instead, follow the [self-hosted guide](../RemoteMCP/README.md).
