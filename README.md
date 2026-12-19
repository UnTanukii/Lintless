# Lintless

Native macOS cleaner and system check in Swift. Clears caches, logs and old downloads, finds the node_modules and build folders of projects you no longer touch, package manager caches, Xcode data and unused Homebrew formulae. Lists every app with its size, origin, updates and energy use, and uninstalls it with its leftovers. Shows what drains the battery, the memory and the network, checks battery health, maps the disk and flags suspicious processes. Built with SwiftUI, AppKit, IOKit and Security.

Free and open source (GPL-3.0). Version 1.0.0. macOS 26 or later. English and French.

![Lintless overview](docs/overview.webp)

## Build & run

```bash
make run        # build/Lintless.app (release), signed, then launched
make debug      # debug build
make test       # unit tests (scanner, safety guard, parsers, versions, treemap, usage deltas, security rules)
```

The script signs with your Apple Development identity when one exists, so permissions survive rebuilds. The app is about 4 MB and uses no third-party package.

## What it does

- **Overview**: free space with a ring that shows how much a cleanup would give back, recommendations built from what Lintless measured (disk almost full, updates, battery, memory pressure, uptime, login items pointing to deleted apps, a full Trash), the apps that used the most energy, data and memory today.
- **System Junk**: app caches, logs, crash reports, saved window states, Mail attachment copies and downloads you have not touched for 90 days. Apple caches and old downloads stay unselected.
- **Developer**: `node_modules`, `.build`, `Pods`, `target`, `.venv`, `.next`, `.gradle` and friends, found next to the file that proves what they are (`package.json`, `Package.swift`, `Cargo.toml` and others). Projects you changed recently stay unselected, and each line says which command brings the folder back (`npm install`, `pnpm install`, `bun install`, `yarn install`, `pod install`). Package caches of npm, npx, pnpm, Bun, Yarn, pip, uv, Poetry, Cargo, Gradle, Maven, Go, CocoaPods, Carthage, SwiftPM, Composer, Deno, Electron, Playwright and Puppeteer. Old Node.js versions from nvm, fnm and Volta. Xcode DerivedData, device support files, archives and unavailable simulators. Old Homebrew versions and downloads, listed one by one, and formulae nothing depends on.
- **Large Files** and **Duplicates**: files above a size you pick, and identical files compared by content (size, then the first 64 KB, then the full SHA-256). Nothing is selected for you.
- **Applications**: every installed app with its version, available update, origin (App Store, Homebrew cask, the website it was downloaded from), signature, size, average energy impact, data per day and last opened date. Uninstall shows the bundle and every related file in Library, and you uncheck what you want to keep. Files matched only by name stay unselected. A second tab lists leftovers of apps that are already gone.
- **Updates**: Homebrew formulae and casks (upgraded in place), App Store apps through Apple's public catalog (opened in the App Store, or upgraded with `mas` when it is installed), and apps that update themselves through their Sparkle feed.
- **Login Items**: launch agents and daemons with the app they belong to, how they run (at login, all the time, when needed) and a switch to turn yours off. Items whose program is gone can be moved to the Trash.
- **Battery**: charge, maximum capacity, condition, cycles, temperature, whether Optimized Battery Charging and a charge limit are on, and advice based on those readings.
- **Energy** and **Network**: live energy impact (same scale as Activity Monitor) and data per app, plus today and the last 7 days from a small background agent.
- **Memory**: memory pressure, used memory, compressed memory and swap, the apps that use the most RAM with a Quit button, and how long the Mac has been running since the last restart.
- **Suspicious Activity**: warning signs, not an antivirus. Names of known crypto miners, programs named like a macOS process but running from elsewhere, programs running from temporary or hidden folders, files deleted while running, unsigned programs that keep a core busy, login items that start download scripts or pretend to come from Apple. Each finding shows its signature and lets you quit it, show it in Finder, move it to the Trash or mark it as trusted.
- **Disk Map**: a treemap of any folder, drill down with a click, reveal or trash from the list.
- **Setup assistant** on first launch to pick sections, reminders, permissions and a first scan. Every section can be turned off in Settings › Sections, and tips in each section can be hidden or brought back.

## Safety

- Nothing is removed until you click, and the confirmation says what and how much.
- Files go to the Trash. Only `brew cleanup`, `brew uninstall` and `simctl delete` are final, and the app says so before running them.
- A guard in the core refuses to touch `/`, your home folder, its top folders (Documents, Desktop, Pictures, Library and the rest), keychains, Mail, Messages, iCloud Drive, photo libraries, projects with a `.git` folder and anything outside your home except apps in `/Applications`. It runs before every removal, whatever screen asked for it.
- Lintless never empties the Trash.

## Background agent

`LintlessAgent` is registered with `SMAppService` as a user agent, no administrator password. launchd starts it every 5 minutes. It samples energy, CPU time and network bytes of your processes for a fraction of a second, writes hourly totals to `~/Library/Application Support/Lintless/usage.json`, then quits. It keeps 7 days by default. Once a week, if the reminder is on and at least 2 GB can be freed, it opens Lintless hidden to post a notification. Turning off both history and the reminder unregisters it.

## Privacy

- No account, no analytics. The only network requests are Apple's iTunes lookup for App Store versions and the update feeds that apps declare themselves, both of which can be turned off in Settings › Updates.
- Charging settings are read through the system `PowerUI` framework, read only, with a check of each method before calling it.

## Permissions

- **Full Disk Access**: optional. Without it Lintless can't measure Mail attachments and some app containers, and macOS may ask before Lintless reads Desktop, Documents or Downloads.
- **Notifications**: only for the cleanup reminder.

## Updates

Once a day Lintless asks GitHub for the latest release of this repository. When a newer version exists, it shows a recommendation and offers to open the release page. Turn it off or check by hand in Settings › General, or with Lintless › Check for Lintless Updates….

To publish a version, bump `CFBundleShortVersionString` in `Resources/Info.plist`, build with `make build`, then create a GitHub release tagged `v1.1.0` (for example) with `Lintless.app` zipped as an asset.

## Credits

Made by [tanukii](https://untanukii.tech) and [StevenTed](https://github.com/StevenTedYT).

## License

GPL-3.0. See [LICENSE](LICENSE).
