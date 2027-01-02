<div align="center">

<img src="docs/logo.png" width="128" alt="Poor Richard logo: a face that is half sleeping moon and half waking sun">

# Poor Richard

A native macOS app that helps you stop using the Mac in the evening and get into bed on time.

<em>"Early to bed and early to rise makes a man healthy, wealthy, and wise."</em><br>
— Benjamin Franklin, as Poor Richard

</div>

## How it works

You select a lock time, a bedtime, and a wake time.

- **Before lock time,** the Mac gets harder to use in steps, so it is easier to stop. For example, the screen loses its colors and the internet gets slow. This is the wind-down.
- **At lock time,** the Mac locks until your wake time. Your apps stay open behind the lock screen. You can borrow extra time until bedtime, but each minute costs 3 minutes on later nights. For example, if you use 10 minutes, the Mac locks 30 minutes earlier the next night.
- **By bedtime,** you go to bed. You confirm this with a button on the lock screen, or you answer "Were you in bed by 22:30?" the next morning. The app cannot check your answer, so it trusts you.
- **In the morning,** you get a reward if the night was successful. You choose a topic, for example art, history, chess, poems, living things, or inventions. The app then shows a card: a short text, often with a picture, or a chess puzzle.
- **A calendar** shows the result of each night. **Statistics** show your trends: successful nights, the time when you go to bed, borrowed time, and your reasons for it.

A night is **successful** if you use no extra time and go to bed by bedtime.

You can change the rules only in the morning. So you cannot make the rules weaker when you are tired.

<p align="center">
<img src="docs/screenshots/calendar.png" width="51%" alt="The calendar with the result of each night in November">
<img src="docs/screenshots/statistics.png" width="47%" alt="The statistics: successful nights, average time to bed, and borrowed time">
</p>

## Install

You need macOS 26 or later and an administrator password. You can download the app or build it yourself.

### Download

1. Download `Poor-Richard-….zip` from the [releases](https://github.com/kenjasoft/poor-richard/releases) and open it.
2. Open "Poor Richard". macOS refuses this the first time, because the app has no Apple Developer signature. Click "Done", and not "Move to Trash".
3. Open System Settings › Privacy & Security and scroll down. Click "Open Anyway" next to "Poor Richard", and confirm.
4. In the window of the app, click "Install" and enter your administrator password.

To check the download first, compare the output of `shasum -a 256 Poor-Richard-*.zip` with the `.sha256` file of the release.

### Build it yourself

You also need Xcode 26 or later. macOS does not block an app that you build yourself, so you can skip the "Open Anyway" step.

```sh
git clone https://github.com/kenjasoft/poor-richard.git
cd poor-richard
make install
```

### After the installation

The setup guide opens. It explains the rules, and you select your times. **The Mac does not lock before you agree to the rules in this guide.**

- The guide asks for the Accessibility permission. Without it, shortcuts such as Cmd-Shift-5 can interrupt the lock screen.
- You can change all settings until the first lock time. After that, you can change most of them only in the morning.
- You can make a bedtime checklist, for example "Teeth" and "Alarm set". The lock screen shows it when you confirm that you go to bed. You can change it at any time.
- You can close or shut down the Mac before lock time. If it is off or asleep at lock time, the app asks you in the morning if you went to bed on time.

To update the app, install the new version in the same way. Your history and your settings stay.
If you update with a download, allow the Accessibility permission again in Settings › Protection.

## The rules in short

| Rule | Standard value |
|---|---|
| Borrow time | Between lock time and bedtime, 15 minutes at a time, after a short wait and a typed reason |
| Cost | You owe 3 minutes for each minute that you use. If you use less than 5 minutes, you pay for 5. |
| Minutes that you owe | The Mac locks earlier until you owe nothing, at most 60 minutes each night. On these nights, you cannot borrow. Bedtime and wake time do not change. |
| Emergency unlock | For times when you cannot borrow, for example after bedtime. One time each night, 15 minutes, after a wait of 10 minutes. You then owe 180 more minutes. |
| You go to bed late, or you do not confirm | You owe no extra minutes. The night is not successful, so you get no card. |
| Planned late nights | You can set a later lock time and bedtime for 2 nights each month. Plan each one at least 24 hours before, on a morning when you owe nothing. |
| Settings | Stricter values start tonight. Other changes start tomorrow night. |

## Wind-down

In Settings › Wind-Down, select a preset: Gentle, Standard, or Strict. A new installation uses Standard.
You can also change the timeline. Drag a step to change its start time, or use the arrow keys. Most steps have a level, for example the network speed.

<p align="center">
<img src="docs/screenshots/wind-down.png" width="480" alt="The wind-down settings: a timeline with the start of each step before lock time">
</p>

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
- When "Block sites" or "Only allowed sites" starts, the app closes all open web connections. Without this, a blocked page that is already open continues to work.
- This can also stop a download from a site that is not blocked. Start the download again.
- "Block sites" closes the connections 5 more times in the next 15 minutes, because a browser can remember a blocked site for some minutes.
- Most browsers obey "Block sites" immediately. Firefox is different: if it is already open, it can need about 6 minutes. If its secure DNS setting is "Max Protection", it opens no new sites at all.

All steps stay active until wake time. Then your own display colors, color filter, refresh rate, volume, and network come back, and hidden apps show again. This also happens after a crash, when the app starts again.

## Lock screen

The lock screen covers all displays from lock time until wake time. It shows the time and your bedtime.

<p align="center">
<img src="docs/screenshots/lock-screen.png" width="720" alt="The lock screen at 21:30, with the buttons Going to bed, Note for the morning, and Borrow 15 minutes">
</p>

- **Going to bed** opens your bedtime checklist. When you confirm that you go to bed, the display turns off.
- **Note for the morning** saves a thought for later, so you do not need the Mac for it. The app shows you the note the next morning.
- **Borrow 15 minutes** unlocks the Mac for a short time. When you cannot borrow, for example after bedtime, you see **Emergency unlock** in its place.

- One minute before the lock, a countdown shows in the top right corner. You cannot switch it off.
- At the lock, the app pauses your music or video. If two apps play at the same time, it pauses only the newest one.
- Press Esc to turn the display off.

## Morning cards

There are 12 topics: art, history, chess, wisdom, space, science, mathematics, poems, places, living things, inventions, and thought experiments.
After a successful night, the app shows up to 3 of them. Choose one to see the card. The card goes into your collection.
After a night that is not successful, you get no card, and the next choice has fewer topics. Successful nights bring the topics back. On some mornings, you get a second card.

<p align="center">
<img src="docs/screenshots/choose-card.png" width="360" alt="The morning choice between three topics: great buildings and places, ideas in science, and living things">
<img src="docs/screenshots/space-card.png" width="378" alt="A space card with a NASA picture of Earth and a short text">
</p>

- The app prepares the cards during the day. The morning needs no network. If a download fails, you get a chess, wisdom, or poem card in its place.
- On a chess card, you find the move on the board. Click a piece and then its square, or use the arrow keys and Space.
- If you do not choose a card in the morning, you can choose it later that day in Collection.
- In Settings › Rewards, choose the topics and the wisdom texts. You can also use the card picture as wallpaper for the day.

## Uninstall

Before the first lock time, use Settings › Protection or `make uninstall`.
After that, you need two mornings: request the uninstall in Settings › Protection, and complete it there on a later morning. `make uninstall` obeys the same rule.
Both ways delete all data of the app, also your notes.

## If a bug locks you out

To stop the app, delete the file that starts its background program (the daemon).

1. Restart the Mac in Safe Mode. If you can use the Mac there, open Terminal and run this command:

   ```sh
   sudo rm "/Library/LaunchDaemons/com.kenjasoft.poorrichard.daemon.plist"
   ```

2. If the lock screen also shows in Safe Mode, start macOS Recovery. Open Terminal from the Utilities menu and run this command:

   ```sh
   rm "/Volumes/Data/Library/LaunchDaemons/com.kenjasoft.poorrichard.daemon.plist"
   ```

   If the Data volume has another name, for example `Macintosh HD - Data`, use that name. `ls /Volumes` shows all names. If the volume is not there, mount it with Disk Utility.
3. Restart the Mac. The app does not start anymore. Then delete the folder `/Library/Application Support/PoorRichard`.

If the display stays gray, switch off the color filter in System Settings › Accessibility › Display.
If some sites stay blocked, delete the lines that end with `# Poor Richard` from the file `/etc/hosts`. A restart removes all other network limits.

## What the daemon does

The daemon is a background program with the name `poorrichardd`. It runs as root. It owns the schedule, the minutes that you owe, and the history, so your user account cannot edit them. The app asks the daemon for each change, and the daemon checks the rules again.

- It starts the app again if the app stops. If the lock screen cannot show, it turns the display off.
- It ignores a manual clock change until the next wake time. During the night, it also ignores a manual time zone change.
- It records attempts to avoid the rules, for example a changed clock or deleted files. The night is then not successful. You owe no extra minutes.
- It records sleep, wake, shutdown, and start. A night without you at the Mac does not count, except if you say in the morning that you went to bed on time.
- It applies the network steps of the wind-down with the packet filter of macOS (`pf`) and with marked lines in `/etc/hosts`.

The daemon sends nothing about you. For the step "Only allowed sites", it looks up the addresses of your allowed sites. For "Block sites", it looks up the addresses of 5 secure DNS servers, so a browser cannot use them to avoid the block.

## Privacy

The app has no accounts and no telemetry. All data stays on your Mac.
For the cards, the app downloads texts and pictures from Wikipedia, Wikimedia Commons, The Metropolitan Museum of Art, and NASA. These sites see your IP address and the name of the app.

## Development

```sh
make test
make app       # The DEBUG app in build/debug, with an escape hatch and a fake clock
make release   # The release app in build/release, with a check that it contains no DEBUG code
make zip       # The download for a release: Apple silicon and Intel, with an ad-hoc signature
swift run BuildContent science   # Builds one card list again. Without a name, it shows the names of all lists
LIVE_CARDS=3 swift test --filter LiveContentTests   # Downloads real cards and checks them
```

`make app` makes a local signing certificate one time. macOS then keeps the privacy permissions after each build.

To try a night with the fake clock:

```sh
"build/debug/Poor Richard.app/Contents/MacOS/PoorRichard" --folder /tmp/poor-richard --start 2026-11-01T21:29:00 --skip-setup
```

Without `--skip-setup`, the setup guide opens. The lock screen appears after one minute. **To close it in a DEBUG build, press Shift-Esc five times.**
This makes the file `/tmp/poorrichard-unlock`. The lock stays off until you remove this file.

`scripts/test-daemon.sh` tests the parts of the daemon that need root. You must stay at the Mac, and it takes about 7 minutes.
`make app && sudo scripts/test-network.sh` tests the network steps. It takes 3 to 10 minutes and interrupts the network for a short time.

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

## License

The code and the icon have the [MIT license](LICENSE). The license does not cover the content of the reward cards. Each card shows its own source and license. See [CONTENT-LICENSES.md](CONTENT-LICENSES.md).
