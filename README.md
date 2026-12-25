# Poor Richard

A native macOS app that helps you stop using the Mac in the evening and get into bed on time.

> "Early to bed and early to rise makes a man healthy, wealthy, and wise."
> — Benjamin Franklin, as Poor Richard

**Status: in development. There is no app to install yet.** The rules engine and its tests are complete. The lock screen is next.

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
make build
make test
```

| Folder | Contents |
|---|---|
| `Sources/PoorRichardCore` | All rules: schedule, borrowing, debt, check-in, night status, rewards. No I/O. |
| `Sources/PoorRichardStore` | Saves the state to a file. |
| `Sources/PoorRichardTestSupport` | A fake clock for tests and DEBUG builds. |
| `prototypes` | Feasibility tests. Not part of the app. |

## License

The code has the [MIT license](LICENSE). The license does not cover the content of the reward cards. Each card will show its own source and license.
