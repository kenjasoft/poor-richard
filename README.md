# Poor Richard

A native macOS app that helps you stop using the Mac in the evening and get into bed on time.

> "Early to bed and early to rise makes a man healthy, wealthy, and wise."
> — Benjamin Franklin, as Poor Richard

**Status: in development.** All main functions work. The setup guide and the ready-made download are not ready.

## How it will work

- **Wind-down.** Before lock time, the Mac becomes less pleasant in steps, for example grayscale and a slow network.
- **Lock time.** The Mac locks. You can borrow time until bedtime. Each borrowed minute costs 3 minutes of earlier lock time on later nights.
- **Check-in.** Before bedtime, you go back to the Mac and confirm "I'm going to bed now".
- **Morning reward.** After a clean night, you select a short card about art, history, chess, wisdom, space, or science.
- **Nights calendar.** A calendar shows the result of each night.

You can change the settings only in the morning. The tired night self cannot change the rules.

## Install

You need macOS 26 or later and Xcode 26 or later.

```sh
make install
```

The command builds the app on your Mac and asks for your administrator password. Then do these steps:

1. Look for the moon in the menu bar.
2. Open Settings and select your times. **After the first lock time, the settings open only in the morning.**
3. In Settings › Protection, allow the Accessibility permission. Without it, shortcuts such as Cmd-Shift-5 can interrupt the lock screen.

To update the app, run `make install` again. Your nights and your debt stay.

## Wind-down

In Settings › Wind-Down, select a preset: Gentle, Standard, or Strict. A new installation uses Standard.
You can also change the timeline. Drag a step to change its start time, or use the arrow keys. Most steps have a level.

| Group | Steps |
|---|---|
| Display | Grayscale, brightness limit, warm colors, dark edges, lower refresh rate |
| Network | Lower speed, delay, block sites, only allowed sites, no network |
| Apps | Block apps, launch delay, app time limit, quit apps with a warning, one app at a time |
| Sound and input | Volume limit, slower scrolling |
| Prompts | Typed prompt, full-screen pause, save-work prompt |

- Slower scrolling needs the Accessibility permission.
- The app steps never stop Finder, FaceTime, Phone, or the system apps of macOS.
- "Quit apps" sends a normal quit request 5 minutes after the warning. An app with unsaved work can ask you to save it.
- When a site list starts, open pages and downloads stop, also those of other sites. With "Block sites", this can occur 6 times in the first 15 minutes.
- An open Firefox can need about 6 minutes until it obeys "Block sites". Other browsers obey it immediately.
- With "Max Protection" for secure DNS, Firefox opens no new sites during "Block sites".

All steps stay active until wake time. Then your own display colors, color filter, refresh rate, volume, and network come back, and hidden apps show again. This also happens after a crash, when the app starts again.

## Morning cards

After a clean night, the morning panel shows up to 3 categories. Select one to see the card. It goes into your collection.
After missed nights, fewer categories show. Clean nights bring them back. On some mornings you get a second card.

- The app prepares the cards during the day. The morning needs no network. If a download fails, a chess or wisdom card replaces the card.
- On a chess card, you find the move on the board. Click a piece and then its square, or use the arrow keys and Space.
- If you select no card in the morning, open Collection later that day.
- In Settings › Rewards, select the categories and the wisdom texts. You can also use the card picture as wallpaper for the day.

## Uninstall

Before the first lock time, use Settings › Protection or `make uninstall`.
After that, request the uninstall in Settings › Protection in one morning, and complete it in a later morning. `make uninstall` obeys the same rule.
Both ways delete all data of the app, also your notes.

## If a bug locks you out

Restart the Mac in Safe Mode. If the lock screen shows there too, start macOS Recovery and open Terminal from the Utilities menu.
Find the Data volume with `ls /Volumes`. Its name is often `Data` or `Macintosh HD - Data`. If it is not there, mount it with Disk Utility. Then delete the file that starts the daemon:

```sh
rm "/Volumes/Data/Library/LaunchDaemons/com.kenjasoft.poorrichard.daemon.plist"
```

In Safe Mode, use `sudo rm` with the same path, without `/Volumes/Data`. Restart the Mac. The app does not start anymore. Then delete the folder `/Library/Application Support/PoorRichard`.
If the display stays gray, switch off the color filter in System Settings › Accessibility › Display.
If some sites stay blocked, delete the lines that end with `# Poor Richard` from the file `/etc/hosts`. A restart removes all other network limits.

## What the daemon does

`poorrichardd` runs as root. It owns the schedule, the debt, and the night records, so your user account cannot edit them. The app asks the daemon for each change, and the daemon checks the rules again.

- It starts the app again if the app stops. If the lock screen cannot show, it turns the display off.
- It ignores a manual clock change until the next wake time. During the night, it also ignores a manual time zone change.
- It records tamper events, for example a changed clock or deleted files. The night then counts as missed. There is no extra debt.
- It records sleep, wake, shutdown, and start. A night without you at the Mac is an "away" night.

- It applies the network steps of the wind-down with the packet filter of macOS (`pf`) and with marked lines in `/etc/hosts`.

The daemon sends nothing about you. For the step "Only allowed sites", it looks up the addresses of your allowed sites. For "Block sites", it looks up the DNS servers of Firefox.

## Honest limits

Poor Richard makes a bypass more work than going to bed. It cannot stop a determined user with administrator rights.
These ways around it stay open: macOS Recovery, another device, a second account, and a false check-in.
A VPN, a proxy, or a custom secure DNS server in Firefox can go around the block list.
The check-in is an honor system. The app has no accounts and no telemetry.
For the cards, the app downloads texts and pictures from Wikipedia, Wikimedia Commons, The Metropolitan Museum of Art, and NASA. These sites see your IP address and the name of the app.

## Development

```sh
make test
make app       # The DEBUG app in build/debug, with an escape hatch and a fake clock
make release   # The release app in build/release, with a check that it contains no DEBUG code
swift run BuildContent science   # Makes one card list again: artworks, space, science, chess, or wisdom
LIVE_CARDS=3 swift test --filter LiveContentTests   # Downloads real cards and checks them
```

`make app` makes a local signing certificate one time. macOS then keeps the privacy permissions after each build.

To try a night with the fake clock:

```sh
"build/debug/Poor Richard.app/Contents/MacOS/PoorRichard" --folder /tmp/poor-richard --start 2026-11-01T21:29:00
```

The lock screen appears after one minute. **To close it in a DEBUG build, press Esc five times.**
This makes the file `/tmp/poorrichard-unlock`. The lock stays off until you remove this file.

`scripts/test-daemon.sh` tests the parts of the daemon that need root. It needs a person and about 7 minutes.
`make app && sudo scripts/test-network.sh` tests the network steps. It needs 3 to 10 minutes and interrupts the network for a short time.

| Folder | Contents |
|---|---|
| `Sources/PoorRichardCore` | All rules: schedule, borrowing, debt, check-in, night status, rewards. No I/O. |
| `Sources/PoorRichardStore` | Saves the state and the notes to files. |
| `Sources/PoorRichardSystem` | Power events, system clocks, and the messages between the app and the daemon. |
| `Sources/PoorRichardDaemon` | The root daemon: trusted time, state, supervision of the app, network limits. |
| `Sources/PoorRichardContent` | The cards: downloads, license filter, chess rules, collection. |
| `Sources/PoorRichardApp` | The app: lock screen, menu bar item, settings, morning panel, collection, wind-down effects. |
| `Sources/PoorRichard`, `Sources/poorrichardd` | The start of each program. |
| `App`, `scripts` | The app bundle, the launchd files, the installation, the signing, and the release check. |
| `Content`, `tools` | The card lists, and the tool that makes them. |
| `Sources/PoorRichardTestSupport` | A fake clock and a fake network for tests and DEBUG builds. |
| `prototypes` | Feasibility tests. Not part of the app. |

## License

The code has the [MIT license](LICENSE). The license does not cover the content of the reward cards. Each card shows its own source and license. See [CONTENT-LICENSES.md](CONTENT-LICENSES.md).
