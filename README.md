# Poor Richard

A native macOS app that helps you stop using the Mac in the evening and get into bed on time.

> "Early to bed and early to rise makes a man healthy, wealthy, and wise."
> — Benjamin Franklin, as Poor Richard

**Status: in development.** The rules, the lock screen, the check-in, borrowing, the Nights calendar, the protection daemon, and the first wind-down effects work. The wind-down effects for the network and for apps, and the morning cards, are not ready.

## How it will work

- **Wind-down.** Before lock time, the Mac becomes less pleasant in steps, for example grayscale and a slow network.
- **Lock time.** The Mac locks. You can borrow time until bedtime. Each borrowed minute costs 3 minutes of earlier lock time on later nights.
- **Check-in.** Before bedtime, you go back to the Mac and confirm "I'm going to bed now".
- **Morning reward.** After a clean night, you select a short card about art, history, chess, or science.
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

In Settings › Wind-Down, you make a list of steps. Each step has a start time before the lock time, and most steps have a level.
These steps are available: grayscale, brightness limit, warm colors, dark edges, lower refresh rate, volume limit, typed prompt, full-screen pause, and save-work prompt.
A new installation starts with grayscale and a brightness limit at 60 minutes, and a pause every 5 minutes and a save-work prompt at 15 minutes before the lock time.

All steps stay active until wake time. Then your own display colors, color filter, refresh rate, and volume come back. This also happens after a crash, when the app starts again.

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

## What the daemon does

`poorrichardd` runs as root. It owns the schedule, the debt, and the night records, so your user account cannot edit them. The app asks the daemon for each change, and the daemon checks the rules again.

- It starts the app again if the app stops. If the lock screen cannot show, it turns the display off.
- It ignores a manual clock change until the next wake time. During the night, it also ignores a manual time zone change.
- It records tamper events, for example a changed clock or deleted files. The night then counts as missed. There is no extra debt.
- It records sleep, wake, shutdown, and start. A night without you at the Mac is an "away" night.

It makes no network connections.

## Honest limits

Poor Richard makes a bypass more work than going to bed. It cannot stop a determined user with administrator rights.
These ways around it stay open: macOS Recovery, another device, a second account, and a false check-in.
The check-in is an honor system. The app has no accounts and no telemetry.

## Development

```sh
make test
make app       # The DEBUG app in build/debug, with an escape hatch and a fake clock
make release   # The release app in build/release, with a check that it contains no DEBUG code
```

`make app` makes a local signing certificate one time. macOS then keeps the privacy permissions after each build.

To try a night with the fake clock:

```sh
"build/debug/Poor Richard.app/Contents/MacOS/PoorRichard" --folder /tmp/poor-richard --start 2026-11-01T21:29:00
```

The lock screen appears after one minute. **To close it in a DEBUG build, press Esc five times.**
This makes the file `/tmp/poorrichard-unlock`. The lock stays off until you remove this file.

`scripts/test-daemon.sh` tests the parts of the daemon that need root. It needs a person and about 7 minutes.

| Folder | Contents |
|---|---|
| `Sources/PoorRichardCore` | All rules: schedule, borrowing, debt, check-in, night status, rewards. No I/O. |
| `Sources/PoorRichardStore` | Saves the state and the notes to files. |
| `Sources/PoorRichardSystem` | Power events, system clocks, and the messages between the app and the daemon. |
| `Sources/PoorRichardDaemon` | The root daemon: trusted time, state, supervision of the app. |
| `Sources/PoorRichardApp` | The app: lock screen, menu bar item, settings, morning panel, wind-down effects. |
| `Sources/PoorRichard`, `Sources/poorrichardd` | The start of each program. |
| `App`, `scripts` | The app bundle, the launchd files, the installation, the signing, and the release check. |
| `Sources/PoorRichardTestSupport` | A fake clock for tests and DEBUG builds. |
| `prototypes` | Feasibility tests. Not part of the app. |

## License

The code has the [MIT license](LICENSE). The license does not cover the content of the reward cards. Each card will show its own source and license.
