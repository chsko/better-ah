# Companion app on your PC

The companion app keeps Better AH's sell times and price history data fresh on your PC. It downloads
`SellTimes.lua` and `PriceHistory.lua` from the sell times site into the BetterAH addon folder every
hour and at logon, so the in-game hint and the Browse price history are up to date after a `/reload`.
Spec #215, tickets #220 and #332.

## Install or upgrade

1. Open the latest **Better AH companion** release on GitHub (Releases, tag `companion-v…`) and
   download **`BetterAH-Companion-Setup.exe`**.
2. Run it. Windows SmartScreen may say "Windows protected your PC" because the setup is not
   signed: click **More info**, then **Run anyway**.
3. Pick your BetterAH addon folder, the one with `BetterAH.toc` in it. The setup offers
   `%USERPROFILE%\better-ah\BetterAH` (or the BetterAH folder in WoW's `_forever_\Interface\AddOns`)
   when it finds the addon there, and refuses a folder without `BetterAH.toc`.
4. The last page says **Sync is on**. `/reload` in game once the first sync has finished.

The setup installs for your Windows user only and needs no administrator rights. It copies the
programs to `%LOCALAPPDATA%\better-ah-companion`, adds a Task Scheduler task called
**Better AH sync** and runs it once. The task runs hourly at :45 and a minute after you log on,
and catches up after the PC was off.

Upgrades install themselves from the tray icon (see below); you can also run the setup of the new release. It stops a running sync first, skips the folder
page and keeps the folder you picked last time. It also works over a companion installed by hand
with `better-ah-companion.exe install` (versions up to 0.2.0); pick the folder once.

Silent install, for scripts: `BetterAH-Companion-Setup.exe /VERYSILENT /TARGET="C:\…\BetterAH"`.
It exits with a non-zero code when the folder has no `BetterAH.toc` or the task can't be added.

## Tray icon

The setup also puts the Better AH icon in the notification area (the tray) and starts it at logon.
Untick "Show the Better AH icon in the tray" on the folder page, or pass `/NOTRAY` to a silent
install, to go without it; upgrades keep your choice.

- Hover it to see the last sync time and whether it worked. A red dot means the last sync failed;
  the tooltip says why and when the last good sync was.
- Click it for the menu: **Sync now** (starts the Better AH sync task), **Open sell times page**,
  **Open sync log**, and **Quit**.
- **Updates:** the icon checks GitHub for a newer companion a minute after it starts and then once a
  day, and installs it on its own: it downloads the setup, checks it against the SHA-256 GitHub
  lists and runs it silently, keeping your folder and tray choice. The tooltip shows "Downloading"
  and "Updating" meanwhile. A failed automatic download is retried an hour later. A failed install
  says so once and is not retried on its own.
- One menu item handles updates and its label follows the state: **Check for updates (0.5.1)** or
  **Up to date (0.5.1)** (click to check, and install what it finds), **Checking for updates...**,
  **Downloading X...**, **Updating to X...**, or **Install X** when a found update hasn't installed yet (its download or setup failed). Results show
  as a Windows notification, not a window to click away. The setup's log is
  `%LOCALAPPDATA%\better-ah-companion\update.log`. Versions before 0.4.0 have no updater.
- The icon only shows status. Quitting it does not stop the hourly sync, which the task does.
  It comes back at the next logon, or start `better-ah-companion-tray.exe` from
  `%LOCALAPPDATA%\better-ah-companion`.

## Check it

- Task Scheduler › Task Scheduler Library shows **Better AH sync** with its last run result.
- `%LOCALAPPDATA%\better-ah-companion\sync.log` gets one line per file per run:
  `updated SellTimes.lua (… bytes)`, `PriceHistory.lua unchanged` or `error: PriceHistory.lua: …`.
  Only a `SellTimes.lua` error makes the task's last run result a failure.
- `BetterAH\SellTimes.lua` and `BetterAH\PriceHistory.lua` exist. They are gitignored, so
  `git status` stays clean.
- In game, `/reload` picks up the new file.

## Remove

Settings › Apps › Installed apps › **Better AH companion** › Uninstall. It closes the tray icon, removes the task and
`%LOCALAPPDATA%\better-ah-companion` (the programs and `sync.log`). The addon folder and its data
files stay.

## Sync by hand

Double-clicking `better-ah-companion.exe` only explains what it is. In a terminal:

```powershell
schtasks /Run /TN "Better AH sync"     # sync now, into the folder you picked in the setup
cd $env:LOCALAPPDATA\better-ah-companion
.\better-ah-companion.exe sync --target "<your BetterAH folder>"
.\better-ah-companion.exe --version
```

`better-ah-companion.exe install [--target <folder>]` and `uninstall` still add and remove the task
by hand; `install` copies the two programs from the folder it runs in, so keep both from the same
release together.

The addon works as before without the file. The sell time hint just doesn't show.

## Publishing a new version (maintainers)

Actions › **Companion release** › Run workflow, with a version like `0.1.0`. It tests, builds
the Windows binaries, builds `BetterAH-Companion-Setup.exe` with Inno Setup
(`companion/installer/companion.iss`), installs, upgrades and uninstalls it silently, and creates
the `companion-v<version>` release with the setup and both programs. CI runs the same setup test on
every pull request.
