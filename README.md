# Lintless

Native macOS cleaner and system check in Swift. Clears caches, build folders and old Homebrew versions, uninstalls apps without leftovers and shows what drains your battery, memory and network.
Liquid Glass design, **macOS 26 or later**. Free and open source.

![Lintless overview](docs/overview.webp)

## Build & run

Lintless is not shipped as a download. You build it yourself, so it is signed with your own identity and nothing runs on your Mac that you haven't compiled.

```bash
git clone https://github.com/UnTanukii/Lintless.git
cd Lintless
make run        # build/Lintless.app (release), signed, then launched
```

```bash
make debug      # debug build
make test       # unit tests (scanner, safety guard, parsers, versions, treemap, usage, security rules)
```

The script signs with your Apple Development identity when one exists, so permissions survive rebuilds. Copy `build/Lintless.app` to `/Applications` to keep it. The app is about 5 MB and uses no third-party package.

## Updating

Once a day Lintless reads the version number in `Resources/Info.plist` on GitHub. When it is newer than yours, Lintless offers to open this page. Then:

```bash
git pull
make run
```

You can turn the check off in Settings › General, or run it with Lintless › Check for Lintless Updates….

## Features

- **Overview**: free space, recommendations built from what Lintless measured (disk almost full, updates, battery, memory pressure, uptime, login items of deleted apps, a full Trash) and the apps that used the most energy, data and memory today.
- **System Junk**: app caches, logs, crash reports, saved window states, Mail attachment copies and downloads untouched for 90 days. Apple caches and old downloads stay unselected.
- **Developer**: `node_modules`, `.build`, `Pods`, `target`, `.venv`, `.next`, `.gradle` and others, found next to the file that proves what they are. Recent projects stay unselected, and each line says which command brings the folder back. Caches of npm, pnpm, Bun, Yarn, pip, uv, Cargo, Gradle, Go, CocoaPods, SwiftPM, Playwright and more. Old Node.js versions, Xcode DerivedData, device support files and unavailable simulators. Old Homebrew versions, listed one by one, and formulae nothing depends on.
- **Large Files** and **Duplicates**: files above a size you pick, and identical files compared by content. Nothing is selected for you.
- **Applications**: every app with its version, available update, origin (App Store, Homebrew, the website it came from), signature, size, energy and last use. Uninstall lists the app and every related file, and you uncheck what you want to keep.
- **Updates**: Homebrew formulae and casks, App Store apps and apps that update themselves with Sparkle.
- **Login Items**: apps that open at login and background items with the app they belong to, a switch for each, and a way to remove those whose app is gone.
- **Battery**: charge, maximum capacity, condition, cycles, Optimized Battery Charging, charge limit and advice.
- **Energy**, **Memory** and **Network**: live use per app, the last 7 days, RAM pressure and swap, and the time since the last restart.
- **Suspicious Activity**: warning signs, not an antivirus. Known miner names, programs named like macOS processes, programs running from temporary or hidden folders, unsigned programs that keep a core busy, login items that run download scripts.
- **Disk Map**: a treemap of any folder.
- **Setup assistant** on first launch. Every section can be turned off in Settings › Sections.
- **Languages**: English and French.

## Safety

- Nothing is removed until you confirm, and the confirmation says what and how much.
- Files go to the Trash. Only `brew cleanup`, `brew uninstall` and `simctl delete` are final, and Lintless says so first.
- A guard refuses to touch your home folder, its top folders, keychains, Mail, Messages, iCloud Drive, photo libraries, projects with a `.git` folder and anything outside your home except apps. It runs before every removal.
- Lintless never empties the Trash.

## Privacy

- No account and no analytics.
- Network requests: the version check on GitHub, Apple's public catalog for App Store versions, and the update feeds apps declare themselves. Each can be turned off.
- The history agent runs every 5 minutes for a fraction of a second and writes to `~/Library/Application Support/Lintless`. Turning off history and the reminder removes it.

## Permissions

- **Full Disk Access**: optional. Without it Lintless can't measure Mail attachments and some app containers.
- **Notifications**: only for the weekly reminder.
- **Administrator password**: only when you click Show Apps That Open at Login, because macOS keeps that list private.

## Credits

Made by [tanukii](https://untanukii.tech) and [StevenTed](https://github.com/StevenTedYT).

If Lintless freed some space on your Mac, a ⭐ on the repo helps others find it.

## License

GPL-3.0. See [LICENSE](LICENSE).
