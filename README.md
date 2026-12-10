<div align="center">
  <img src="Resources/Brand/Tockpin.svg" alt="Tockpin icon" width="112" height="112">

  <h1>Tockpin</h1>
  <p><strong>A little timer that stays in sight.</strong></p>
  <p>Quick timers, reminders, and focus sessions for macOS.</p>

  <a href="#build-from-source">Build from source</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#optional-mcp">Optional MCP</a>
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

## Optional MCP

The self-hosted Cloudflare Worker in `RemoteMCP/` lets an authorized assistant check whether your Mac is online, create reminders, list active timers, and cancel a reminder. Pair it from **Settings → MCP → Self-hosted** using your own endpoint and setup key. The app must be running to receive remote requests.

Timers and history are stored on the Mac. When you enable MCP, the relay handles the commands and responses needed for the actions you authorize. The public checkout does not contain a hosted endpoint, invite, or live credentials.

## Project layout

| Path | What’s there |
| --- | --- |
| `Sources/` | Native macOS app, timer model, notification delivery, and MCP client |
| `Resources/` | App artwork and the bundled icon set |
| `Tests/` | Native model tests and development checks |
| `RemoteMCP/` | Self-hosted Worker source, tests and [deploy guide](RemoteMCP/README.md) |
| `HostedPilot/` | Experimental hosted pairing and relay source, with tests |

The bundled [Hugeicons](https://hugeicons.com/) artwork retains its [upstream license](Resources/Hugeicons/LICENSE).
