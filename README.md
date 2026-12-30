<div align="center">

<img src="docs/logo.png" width="128" alt="Poor Richard logo: a face that is half sleeping moon and half waking sun">

# Poor Richard

A native macOS app that helps you stop using the Mac in the evening and get into bed on time.

<em>"Early to bed and early to rise makes a man healthy, wealthy, and wise."</em><br>
— Benjamin Franklin, as Poor Richard

</div>

## How it works

- **Before lock time,** the Mac gets harder to use in steps, so it is easier to stop. For example, the screen loses its colors and the internet gets slow. This is the wind-down.
- **At lock time,** the Mac locks until your wake time. Your apps stay open behind the lock screen. You can borrow extra time until bedtime. For each minute that you use, the Mac locks 3 minutes earlier on later nights.
- **By bedtime,** you go to bed. You confirm this with a button on the lock screen, or you answer "Were you in bed by 22:30?" the next morning. The app cannot check your answer, so it trusts you.
- **In the morning,** you get a reward if the night was successful. You choose a topic, for example art, history, chess, poems, living things, or inventions. The app then shows a card: a short text, often with a picture, or a chess puzzle.
- **A calendar** shows the result of each night. **Statistics** show your trends: successful nights, the time when you go to bed, borrowed time, and your reasons for it.

A night is **successful** if you use no extra time and go to bed by bedtime.

You can change the rules only in the morning. So you cannot make the rules weaker when you are tired.

## Install

You need macOS 26 or later and an administrator password. Select one of the two ways.

### Download

1. Download `Poor-Richard-….zip` from the [releases](https://github.com/kenjasoft/poor-richard/releases) and open it.
2. Open "Poor Richard". macOS refuses this the first time, because the app has no Apple Developer signature. Click "Done", and not "Move to Trash".
3. Open System Settings › Privacy & Security and scroll down. Click "Open Anyway" next to "Poor Richard", and confirm.
4. In the window of the app, click "Install" and enter your administrator password.

To check the download first, compare the output of `shasum -a 256 Poor-Richard-*.zip` with the `.sha256` file of the release.

### Build it yourself

You also need Xcode 26 or later. This way has no step in System Settings.

```sh
git clone https://github.com/kenjasoft/poor-richard.git
cd poor-richard
make install
```

### After the installation

The setup guide opens. It explains the rules, and you select your times. **The Mac does not lock before you agree to the rules in this guide.**

- The guide asks for the Accessibility permission. Without it, shortcuts such as Cmd-Shift-5 can interrupt the lock screen.
- You can change all settings until the first lock time. After that, most of them open only in the morning. The bedtime checklist is always open.
- You can close the Mac early. If it is off or asleep at lock time, the app asks you in the morning if you went to bed on time.

To update the app, install the new version in the same way. Your history and your settings stay.
After an update with a download, allow the Accessibility permission again in Settings › Protection.

## The rules in short

| Rule | Standard value |
|---|---|
| Borrow time | Between lock time and bedtime, 15 minutes at a time, after a short wait and a typed reason |
| Cost | You owe 3 minutes for each minute that you use. At least 5 minutes count. |
| Minutes that you owe | The Mac locks earlier until you owe nothing, at most 60 minutes each night. On these nights, you cannot borrow. Bedtime and wake time do not change. |
| Emergency unlock | One time each night, 15 minutes, after a wait of 10 minutes. You then owe 180 minutes. |
| You go to bed late, or you do not confirm | You owe nothing. The night is not successful, so you get no card. |
| Planned late nights | 2 each month, at least 24 hours before, and only when you owe nothing |
| Settings | Stricter values start tonight. Other changes start tomorrow night. The bedtime checklist is not a rule: you can change it at any time, and the change applies immediately. |

## Wind-down

In Settings › Wind-Down, select a preset: Gentle, Standard, or Strict. A new installation uses Standard.
You can also change the timeline. Drag a step to change its start time, or use the arrow keys. Most steps have a level.

| Group | Steps |
|---|---|
| Display | Grayscale, brightness limit, warm colors, dark edges, lower refresh rate |
| Network | Lower speed, delay, block sites, only allowed sites, no network |
| Apps | Block apps, wait to open apps, app time limit, quit apps with a warning, one app at a time |
| Sound and input | Volume limit, slower scrolling |
| Interruptions | A question that you must answer, full-screen pause, reminder to save your work |

- Slower scrolling needs the Accessibility permission.
- The app steps never stop Finder, FaceTime, Phone, or the system apps of macOS.
- "Quit apps" sends a normal quit request 5 minutes after the warning. An app with unsaved work can ask you to save it.
- When a site list starts, open pages and downloads stop, also those of other sites. With "Block sites", this can occur 6 times in the first 15 minutes.
- An open Firefox can need about 6 minutes until it obeys "Block sites". Other browsers obey it immediately.
- With "Max Protection" for secure DNS, Firefox opens no new sites during "Block sites".

All steps stay active until wake time. Then your own display colors, color filter, refresh rate, volume, and network come back, and hidden apps show again. This also happens after a crash, when the app starts again.

## Morning cards

There are 12 topics: art, history, chess, wisdom, space, science, mathematics, poems, places, living things, inventions, and thought experiments.
After a successful night, the app shows up to 3 of them. Choose one to see the card. The card goes into your collection.
After nights that are not successful, you get fewer topics. Successful nights bring them back. On some mornings you get a second card.

- The app prepares the cards during the day. The morning needs no network. If a download fails, a chess, wisdom, or poem card replaces the card.
- On a chess card, you find the move on the board. Click a piece and then its square, or use the arrow keys and Space.
- If you choose no card in the morning, open Collection later that day.
- In Settings › Rewards, choose the topics and the wisdom texts. You can also use the card picture as wallpaper for the day.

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

`poorrichardd` runs as root. It owns the schedule, the minutes that you owe, and the history, so your user account cannot edit them. The app asks the daemon for each change, and the daemon checks the rules again.

- It starts the app again if the app stops. If the lock screen cannot show, it turns the display off.
- It ignores a manual clock change until the next wake time. During the night, it also ignores a manual time zone change.
- It records tamper events, for example a changed clock or deleted files. The night is then not successful. You owe no extra minutes.
- It records sleep, wake, shutdown, and start. A night without you at the Mac does not count, except if you say in the morning that you went to bed on time.
- It applies the network steps of the wind-down with the packet filter of macOS (`pf`) and with marked lines in `/etc/hosts`.

The daemon sends nothing about you. For the step "Only allowed sites", it looks up the addresses of your allowed sites. For "Block sites", it looks up the DNS servers of Firefox.

## Honest limits

Poor Richard makes a bypass more work than going to bed. It is not a security product, and it cannot stop a determined user. These ways around it stay open:

- **Administrator rights.** A user with the administrator password can stop the daemon or delete its files, for example over a remote login. The app records a stop as a tamper event.
- **macOS Recovery and Safe Mode.** There, a user can delete the files of the app.
- **Another account on the same Mac.** The app manages only the account that installed it.
- **Another device.** The app does not know your phone or a second Mac.
- **A shutdown before lock time.** The Mac then does not lock, but you also do not use it.
- **A false answer.** You can say that you went to bed on time when you did not. The app cannot check this.
- **The network.** A VPN, a proxy, or a custom secure DNS server in Firefox can go around the block list.

More limits:

- The app uses some functions of macOS that Apple does not document, for example for grayscale. A new version of macOS can stop one of them. The other steps then continue.
- After a flight to the east across the date line, the repeated evening has no lock.

## Privacy

The app has no accounts and no telemetry. All data stays on your Mac.
For the cards, the app downloads texts and pictures from Wikipedia, Wikimedia Commons, The Metropolitan Museum of Art, and NASA. These sites see your IP address and the name of the app.

## Development

```sh
make test
make app       # The DEBUG app in build/debug, with an escape hatch and a fake clock
make release   # The release app in build/release, with a check that it contains no DEBUG code
make zip       # The download for a release: Apple silicon and Intel, with an ad-hoc signature
swift run BuildContent science   # Makes one card list again. Without a name, the tool shows all names
LIVE_CARDS=3 swift test --filter LiveContentTests   # Downloads real cards and checks them
```

`make app` makes a local signing certificate one time. macOS then keeps the privacy permissions after each build.

To try a night with the fake clock:

```sh
"build/debug/Poor Richard.app/Contents/MacOS/PoorRichard" --folder /tmp/poor-richard --start 2026-11-01T21:29:00 --skip-setup
```

Without `--skip-setup`, the setup guide opens. The lock screen appears after one minute. **To close it in a DEBUG build, press Esc five times.**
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
| `App`, `scripts` | The app bundle, the icon, the launchd files, the installation, the signing, and the release check. |
| `Content`, `tools` | The card lists, and the tool that makes them. |
| `Sources/PoorRichardTestSupport` | A fake clock and a fake network for tests and DEBUG builds. |
| `prototypes` | Feasibility tests. Not part of the app. |

## License

The code and the icon have the [MIT license](LICENSE). The license does not cover the content of the reward cards. Each card shows its own source and license. See [CONTENT-LICENSES.md](CONTENT-LICENSES.md).
