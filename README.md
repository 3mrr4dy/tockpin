<div align="center">
  <img src="Resources/Brand/Tockpin.svg" alt="Tockpin icon" width="112" height="112">

  <h1>Tockpin</h1>
  <p><strong>A little timer that stays in sight.</strong></p>

  <a href="https://github.com/3mrr4dy/tockpin/releases"><strong>Download for Mac</strong></a> ·
  <a href="#install">Install</a> ·
  <a href="#your-first-timer">Your first timer</a> ·
  <a href="#privacy">Privacy</a>
</div>

Tockpin is a free timer that lives in your Mac's menu bar. Drag to pick a few minutes, get back to what you were doing, and it tells you when time is up.

<!-- SCREENSHOTS: add the real ones here (widget with a running timer, full-screen alert, History), then delete this comment. -->

## Install

You need macOS 14 or later. Tockpin runs on Apple silicon and Intel Macs.

1. Download the `.dmg` file from the [Releases page](https://github.com/3mrr4dy/tockpin/releases) and open it.
2. Drag **Tockpin** onto **Applications**.
3. Open Tockpin from Applications. macOS blocks it the first time. Close that message without moving Tockpin to the Trash.
4. Open **System Settings → Privacy & Security**, scroll down to **Security**, and click **Open Anyway** next to the note about Tockpin. The button is there for about an hour after you tried to open the app.
5. Confirm, and enter your login password if macOS asks for it.

You do this once for each version you install. Tockpin has no Dock icon while it's just timing: look for it in the menu bar, at the top right of the screen.

**Why the warning?** Apple checks apps in advance only for developers in its paid program, and Tockpin isn't in it yet. macOS therefore can't tell you who made the app or whether it was changed, so download it only from this page. Apple explains the warning and the steps in [Safely open apps on your Mac](https://support.apple.com/en-us/102445) and [Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/mh40616/mac). If you'd rather not approve it, you can [build it yourself](#build-from-source).

## Your first timer

1. Click the Tockpin icon in the menu bar. A small bar opens with **1 min** in it.
2. Drag the grip at its right end to the right until it shows the minutes you want, up to 99, and let go.
3. Type what it's for, or leave it empty, and press **Return**.

The countdown now runs in the menu bar. Click the icon to see your timers: click one to add time, or point at it and click the **×** to cancel it.

For a longer timer or a set time, press **⌃⌥Space** (Control, Option and Space) and type it: `240` is four hours, and `14:30` is half past two today. Clock times use 24 hours.

- A **Reminder** alerts you and is done. A **Task** stays until you mark it **Done**, and can show its title in the widget. Click the small symbol beside the minutes to switch.
- Right-click the menu bar icon for **History**, **Settings** and **Always on Desktop**, which keeps the timers floating on your screen.

## Shortcuts

These work in any app. Change them, and the four quick timers, in **Settings → Shortcuts**.

| Keys | What it does |
| --- | --- |
| ⌃⌥Space | Open Tockpin and type a timer |
| ⌃⌥1, 2, 3, 4 | Start a 5, 10, 15 or 25 minute reminder |
| ⌃⌥⌫ | Cancel the last reminder |
| ⌃⌥H | Open History |
| ⌃⌥, | Open Settings |

While typing a timer: **Tab** switches between the time and the title, **↑** and **↓** in the title switch between Reminder and Task, **Return** starts it and **Esc** closes it.

## Alerts

Choose in **Settings → Notifications**:

- **Blur Screen** (the default) covers every display with the reminder, and shows even when a Focus is on. It closes by itself after 10 seconds. Turn off **Auto-close after 10 sec** if you want it to wait for you.
- **Regular** sends a normal macOS notification. macOS asks for your permission, and a Focus can hide it.

Both can play a sound and both let you snooze. **Show Test Notification** shows you what to expect.

Tockpin has to be running to alert you. Turn on **Launch at Login** in **Settings → General** so it's always there. A timer that ran out while your Mac was asleep, or while Tockpin was closed, alerts you as soon as it's back.

To get reminders on your iPhone or Apple Watch as well, turn on **Sync with Apple Reminders** in **Settings → General**.

## Connect ChatGPT or Claude

This is optional. Once connected, you can ask ChatGPT or Claude to start a reminder, list your running timers or cancel one.

1. Open **Settings → Assistants** and click **Connect ChatGPT** or **Connect Claude**. Tockpin copies a link and opens your browser.
2. In the assistant, add a custom connector and paste the link.
3. Approve the request that appears on your Mac.

You don't need a Tockpin account, but your ChatGPT or Claude account has to allow custom connectors. Requests only arrive while Tockpin is running. **Disconnect** is in the same place.

## Privacy

Your timers and history stay on your Mac. There is no account, no analytics and no advertising. Tockpin uses the internet for two things:

- **The update check.** Once a day Tockpin asks GitHub for the number of the latest version. The request carries nothing about you or your timers, though GitHub sees your IP address, as any website does. Tockpin never downloads or installs anything by itself. You can turn the check off in **Settings → About**.
- **A connected assistant.** Only if you connect one, Tockpin keeps a link open to its [connection service](HostedPilot/README.md). What you ask for passes through it, including the titles of reminders you start or list that way. The service doesn't store them, and your history isn't sent.

If you turn on **Sync with Apple Reminders**, your timers go into a Tockpin list in Reminders. Apple may then sync that list through your iCloud account.

## Uninstall

1. If you connected an assistant, open **Settings → Assistants** and click **Disconnect**. If you turned on **Launch at Login**, turn it off.
2. Right-click the menu bar icon and choose **Quit Tockpin**.
3. Move **Tockpin** from Applications to the Trash.

That leaves your timers and settings in place in case you come back. To remove them too, choose **Go → Go to Folder…** in the Finder and delete:

- `~/Library/Application Support/Tockpin` (timers and history)
- `~/Library/Preferences/com.amrrady.tockpin.plist` (settings)

If you used Apple Reminders sync, delete the Tockpin list in Reminders yourself.

---

## Build from source

You need macOS 14 or later, the Xcode command-line tools and Python 3.

```sh
git clone https://github.com/3mrr4dy/tockpin.git
cd tockpin
./build.sh --fast
open build/Tockpin.app
```

`--fast` builds for your Mac only. Without it, `./build.sh` makes the universal app that releases use. `./test.sh` runs the model tests, and `Tools/MakeDMG.sh build/Tockpin.dmg` packages the app. [Releasing](docs/RELEASING.md) covers versions, signing and notarization.

To use your own connection service instead of Tockpin's, follow the [self-hosted guide](RemoteMCP/README.md).

### Project layout

| Path | What's there |
| --- | --- |
| `Sources/` | The Mac app |
| `Resources/` | App artwork and the bundled icon set |
| `Tests/` | Model tests and development checks |
| `Tools/` | Icon, sound, screenshot and disk image scripts |
| `docs/` | How to make a release |
| `HostedPilot/` | The connection service behind **Connect ChatGPT** and **Connect Claude** |
| `RemoteMCP/` | The same service for your own Cloudflare account |

The bundled [Hugeicons](https://hugeicons.com/) artwork keeps its [own license](Resources/Hugeicons/LICENSE).
