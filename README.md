<div align="center">
  <img src="Resources/Brand/Tockpin.svg" alt="Tockpin icon" width="112" height="112">

  <h1>Tockpin</h1>
  <p><strong>A little timer that stays in sight.</strong></p>
  <p>Quick timers, reminders, and focus sessions for macOS.</p>

  <a href="#build-from-source">Build from source</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#connect-chatgpt-or-claude">Connect ChatGPT or Claude</a>
</div>

## How it works

Set a duration, get back to what you were doing, and glance at the countdown in the menu bar. Tockpin is for short, everyday timers, not calendar scheduling.

- **Set a timer quickly.** Drag to pick a duration, use a preset, or add a title to remember what it's for.
- **Keep it in sight.** Follow seconds in the menu bar or keep the floating timer visible on your desktop.
- **Choose how it gets your attention.** Use a full-screen alert or a system notification, with sound and snooze controls.
- **Pick up where you left off.** Active timers are stored locally so they can be restored when you reopen the app.

## Build from source

You’ll need **macOS 14 or later**, the Xcode command-line tools, and Python 3. Use an Xcode version that supports the macOS SDK used by your system.

```sh
git clone https://github.com/3mrr4dy/tockpin.git
cd tockpin
./build.sh
open build/Tockpin.app
```

The build generates the app icon and sound assets from source and signs the bundle for local use. It doesn't need an MCP server or account. Run the native model tests with `./test.sh`.

## Connect ChatGPT or Claude

Open **Settings → Assistants** and click **Connect ChatGPT** or **Connect Claude**. Tockpin copies its link and takes you to that assistant’s connector settings: paste the link there, then approve the request on your Mac. There is no account, server or key to set up, and the app must be running to receive requests.

Your assistant can check whether your Mac is online, start reminders, list active timers and cancel a reminder you choose. Timers and history stay on the Mac; the service only passes along the commands you allow.

**Advanced:** to use your own server instead, open **Advanced · use your own server** in the same settings and follow the [self-hosted guide](RemoteMCP/README.md). The hosted service itself is in [`HostedPilot/`](HostedPilot/README.md).

## Project layout

| Path | What’s there |
| --- | --- |
| `Sources/` | Native macOS app, timer model, notification delivery, and MCP client |
| `Resources/` | App artwork and the bundled icon set |
| `Tests/` | Native model tests and development checks |
| `RemoteMCP/` | Self-hosted Worker source, tests and [deploy guide](RemoteMCP/README.md) |
| `HostedPilot/` | Hosted service behind one-click Connect, with tests and [deploy guide](HostedPilot/README.md) |

The bundled [Hugeicons](https://hugeicons.com/) artwork retains its [upstream license](Resources/Hugeicons/LICENSE).
