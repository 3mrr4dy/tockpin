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

The first time it opens, Tockpin shows a short guide. You choose how alerts look, and the last page starts a one-minute timer so you can watch the whole thing happen. After that:

1. Click the Tockpin icon in the menu bar. A small bar opens with **1 min** in it.
2. Drag the grip at its right end to the right until it shows the minutes you want, up to 99, and let go.
3. Type what it's for, or leave it empty, and press **Return**.

<img src="Resources/Screenshots/drag.png" alt="Dragging the grip: the bar has stretched to 45 min and shows when that would end" width="480">

The time left shows in the menu bar. Click the icon to see your timers: click one to add time or stop it, or point at it to read its title and cancel it with the **×**.

<img src="Resources/Screenshots/widget.png" alt="The widget with a reminder at 12 minutes, the task Write the intro at 20 min and a reminder at 45 minutes" width="480">

To type the time instead, press **⌃⌥Space** (Control, Option and Space) in any app:

| Type | To get |
| --- | --- |
| `25` | 25 minutes |
| `1h 15m`, `1.5h` or `90s` | That long, up to 24 hours |
| `2:30pm` or `14:30` | An alert at that time today |

A **Reminder** alerts you and is done. A **Task** stays until you mark it **Done**, and the next one due shows its title in the widget. While you type a timer, click the small symbol beside the time to switch.

### The right-click menu

Right-click the menu bar icon to see your timers, add time to one, or cancel it. Reminders whose alert closed before you answered are listed there under **Missed** until you open the menu or History. **Always on Desktop** keeps the timers floating on your screen. **History** and **Settings** are there too.

<img src="Resources/Screenshots/menu.png" alt="The right-click menu, with a missed reminder, three running timers, and History, Settings and Always on Desktop" width="324">

## Shortcuts

These work in any app. Change them, and the minutes of the four quick timers, in **Settings → Shortcuts**.

| Keys | What it does |
| --- | --- |
| ⌃⌥Space | Open the widget and type a timer |
| ⌃⌥1, 2, 3, 4 | Start a 5, 10, 15 or 25 minute reminder |
| ⌃⌥⌫ | Cancel the last reminder |
| ⌃⌥H | Open History |
| ⌃⌥, | Open Settings |

These work in the widget after you click it or open it with ⌃⌥Space:

| Keys | What it does |
| --- | --- |
| Tab | Switch between the time and the title |
| ↑ and ↓ in the title | Switch between Reminder and Task |
| Return | Start the timer |
| Esc | Close |
| ⌘1 to ⌘5 | Open a timer's menu, then ↑, ↓ and Return to choose |

## Reminders that start by themselves

In **Settings → Automatic**, or with **Automatic Reminders…** in the right-click menu, set a reminder to start when something happens on your Mac. It can alert you right away or later: turn on the Mac, and half an hour later it says *Review messages*. One that waits runs like any other timer, so you can see it in the menu bar and cancel it.

| Starts when | Counts |
| --- | --- |
| I open an app | The app opens, not when you switch to it. If it's already open, quit it with **⌘Q** first. |
| I turn on this Mac | Only after a shutdown or restart. For opening the lid, choose **This Mac wakes up**. |
| This Mac wakes up | The Mac wakes from sleep, or its screen comes back on after at least a minute. If it's locked, once you unlock it. |
| I unlock this Mac | Every unlock, even after a short break. |

**Once a day** means the first time each day. Tockpin has to be running to notice any of this, so turn on **Launch at login**. For **I turn on this Mac** it's required, and the page has the switch for it.

Not sure where an alert came from? While its timer is in the right-click menu, open it there and choose **Edit Automatic Reminder…**. Turning a reminder off, or deleting it, also stops a timer it started that isn't due yet.

## Alerts

Choose in **Settings → Notifications**:

- **Full screen** (the default) covers every display, even during a Focus, and needs no permission. It closes by itself after 10 seconds. Turn off **Close after 10 seconds** if you want it to wait for you.
- **Banner** shows a normal macOS notification. macOS asks for your permission, and a Focus can hide it. If macOS refuses the banner, Tockpin shows the full-screen alert instead.

<img src="Resources/Screenshots/alert.png" alt="The full-screen alert saying Take the bread out, with Close and Snooze Reminder buttons" width="640">

Both can play a sound, and both let you snooze a reminder. Click the eye beside **When a timer ends** to see a test alert.

Tockpin has to be running to alert you. Turn on **Launch at login** in **Settings → General** so it's always there. A timer that ran out while your Mac was asleep, or while Tockpin was closed, alerts you as soon as it's back.

If a full-screen alert closes while you're away, the menu bar icon gets a small dot. Click the icon to see what you missed, and snooze it or mark it done.

To get reminders on your iPhone, iPad or Apple Watch as well, turn on **Sync with Apple Reminders** in **Settings → General**.

## Privacy

Your timers and history stay on your Mac. There is no account, no analytics and no advertising. Tockpin uses the internet for one thing, the update check. Once a day Tockpin asks GitHub for the latest version. The request carries nothing about you or your timers, though GitHub sees your IP address, as any website does. When there's a new version, the right-click menu and **Settings → About** link to its page. Tockpin never downloads or installs anything by itself. To stop asking, turn off **Check for updates every day** in **Settings → About**.

If you turn on **Sync with Apple Reminders**, your timers go into a Tockpin list in Reminders. Apple may then sync that list through your iCloud account.

## Uninstall

1. Turn off **Launch at login** in **Settings → General** if it's on.
2. Right-click the menu bar icon and choose **Quit Tockpin**.
3. Move **Tockpin** from Applications to the Trash.

That leaves your timers and settings in place in case you come back. To remove them too, choose **Go → Go to Folder…** in the Finder and delete these. The last one isn't on every Mac.

- `~/Library/Application Support/Tockpin`: running timers (`ledger.json`), history (`ledger-history.jsonl`) and automatic reminders with the names of their apps (`event-reminders.json`)
- `~/Library/Preferences/com.amrrady.tockpin.plist`: settings
- `~/Library/Saved Application State/com.amrrady.tockpin.savedState`: window positions kept by macOS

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

### Project layout

| Path | What's there |
| --- | --- |
| `Sources/` | The Mac app |
| `Resources/` | App artwork and the bundled icon set |
| `Tests/` | Model tests and development checks |
| `Tools/` | Icon, sound, screenshot and disk image scripts |
| `docs/` | How to make a release, and notes on parts not offered yet |
| `HostedPilot/`, `RemoteMCP/` | A connection service [this version doesn't use](docs/ASSISTANTS.md) |

## License

Tockpin is open source under the [MIT License](LICENSE).

The bundled [Hugeicons](https://hugeicons.com/) artwork keeps its [own license](Resources/Hugeicons/LICENSE).
