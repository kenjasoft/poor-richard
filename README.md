# Poor Richard

A native macOS app that helps you stop using the Mac in the evening and get into bed on time.

> "Early to bed and early to rise makes a man healthy, wealthy, and wise."
> — Benjamin Franklin, as Poor Richard

**Status: in development. There is no app to install yet.** The rules engine is complete. The lock screen, the check-in, borrowing, and the Nights calendar work. The protection daemon is next.

## How it will work

- **Wind-down.** Before lock time, the Mac becomes less pleasant in steps, for example grayscale and a slow network.
- **Lock time.** The Mac locks. You can borrow time until bedtime. Each borrowed minute costs 3 minutes of earlier lock time on later nights.
- **Check-in.** Before bedtime, you go back to the Mac and confirm "I'm going to bed now".
- **Morning reward.** After a clean night, you select a short card about art, history, chess, or science.
- **Nights calendar.** A calendar shows the result of each night.

You can change the settings only in the morning. The tired night self cannot change the rules.

## Honest limits

Poor Richard makes a bypass more work than going to bed. It cannot stop a determined user with administrator rights.
The check-in is an honor system. The app has no accounts and no telemetry.

## Build

You need macOS 26 or later and Xcode 26 or later.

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

| Folder | Contents |
|---|---|
| `Sources/PoorRichardCore` | All rules: schedule, borrowing, debt, check-in, night status, rewards. No I/O. |
| `Sources/PoorRichardStore` | Saves the state and the notes to files. |
| `Sources/PoorRichardApp` | The app: lock screen, menu bar item, settings, morning panel. |
| `Sources/PoorRichard` | The start of the program. |
| `App`, `scripts` | The app bundle, the signing, and the release check. |
| `Sources/PoorRichardTestSupport` | A fake clock for tests and DEBUG builds. |
| `prototypes` | Feasibility tests. Not part of the app. |

## License

The code has the [MIT license](LICENSE). The license does not cover the content of the reward cards. Each card will show its own source and license.
