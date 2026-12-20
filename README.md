# Lintless

Native macOS cleaner and system check in Swift. Clears caches, build folders and old package versions, uninstalls apps without leftovers and shows what drains your battery, memory and network.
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

You need Xcode 26 or its Command Line Tools. The script signs with your Apple Development identity when one exists, so permissions survive rebuilds. Copy `build/Lintless.app` to `/Applications` to keep it. The app is about 5 MB and uses no third-party package.

## Updating

Once a day Lintless reads the version number in `Resources/Info.plist` on GitHub. When it is newer than yours, Lintless offers to open this page. Then:

```bash
git pull
make run
```

You can turn the check off in Settings › General, or run it with Lintless › Check for Lintless Updates….

## How it works

1. **Setup.** On first launch an assistant explains the app, lets you pick the sections you want, the reminder and the history, the folders and disks to skip, then runs a first scan. You can open it again from Settings › General.
2. **Scan.** Scans only read. Lintless walks your home folder with `getattrlistbulk`, asks the tools you have installed (Homebrew, npm and the others) what they hold, and reads app bundles, signatures and battery data through macOS APIs.
3. **Review.** Each section lists what it found with its size and a line saying what the item is and how it comes back. Lintless pre-selects only what is safe to remove, like caches and build folders of projects you haven't touched for 90 days.
4. **Confirm.** Nothing leaves your Mac until you click and confirm. The confirmation says how many items, how much space and whether it can be undone.
5. **Remove.** Files go to the Trash. Old package versions and simulators are removed by their own tool (`brew cleanup`, `port reclaim`, `nix-collect-garbage`, `simctl delete`), which Lintless says before you confirm.
6. **Track.** A small agent can take a measure every 5 minutes so Energy, Memory and Network show the past days, and a weekly notification can tell you when caches have grown or macOS has an update. Both are optional.

The 💡 button at the top left of every section explains how to use it well. The Overview sums up your Mac and lists what deserves a look right now.

## What it supports

### Cleaning

- **System Junk**: app caches, logs, crash reports, saved window states, Mail attachment copies and downloads untouched for 90 days. Apple caches and old downloads stay unselected.
- **Project folders**: `node_modules`, `.build`, `Pods`, `target`, `.venv`, `.next`, `.nuxt`, `.gradle`, `build` and others, found next to the file that proves what they are (`package.json`, `Package.swift`, `Cargo.toml`, …). Recent projects stay unselected, and each line says which command brings the folder back.
- **Package caches**: npm, npx, pnpm, Yarn, Bun, Deno, pip, uv, Poetry, Composer, Cargo, Go, Gradle, Maven, CocoaPods, SwiftPM, Carthage, Electron, Playwright, Puppeteer and Hugging Face models, which stay unselected.
- **Xcode**: DerivedData, old device support files, archives and simulators whose runtime is gone.
- **Old Node.js versions** installed with nvm, fnm or Volta.
- **Large Files** and **Duplicates**: files above a size you pick, and identical files compared by content. Nothing is selected for you, and one copy of each set is always kept.
- **Disk Map**: a treemap of any folder.

### Package managers

Lintless only uses the tools installed on your Mac. The others are greyed out in Settings › Updates and never mentioned in the app.

| Tool | Updates | Cleanup |
| --- | --- | --- |
| Homebrew | formulae and casks, `brew upgrade` per package | old versions and downloads (`brew cleanup`), dependencies nothing needs (`brew uninstall`) |
| MacPorts | `port upgrade` per port, asks for your password | inactive versions and source downloads (`port reclaim`), asks for your password |
| Nix | `nix-env -u` per package in your profile | unused store paths and old profile versions (`nix-collect-garbage -d`) |
| npm | global packages, `npm install -g name@latest` | cache and npx packages |
| pnpm | global packages, `pnpm add -g name@latest` | store |
| pipx | versions from PyPI, `pipx upgrade` | |
| Cargo | versions from crates.io, `cargo install` | registry and git caches |

### Apps and updates

- **Applications**: every app, including those outside `/Applications`, with its version, available update, origin (App Store, Homebrew, the website it came from), signature, size, average energy, memory and data, and last use. Uninstall lists the app and every related file, and you uncheck what you want to keep.
- **Updates**: macOS and system updates, the package managers above, App Store apps and apps that update themselves with Sparkle. macOS updates open Software Update, since only macOS can install them.
- **Login Items**: apps that open at login, background app activity as System Settings shows it, launch agents with a switch for each, and a way to remove those whose app is gone.

### Activity

- **Battery**: charge, maximum capacity, condition, cycles, temperature, Optimized Battery Charging, charge limit and advice based on your readings, with a button to Battery settings.
- **Energy**, **Memory** and **Network**: use per app now, over the last hour, today or the last 7 days. Each app gets a Low, Moderate or High level, and you can show values or their share of the total. Memory also shows pressure, swap and the time since the last restart.
- **Suspicious Activity**: warning signs, not an antivirus. Known miner names, programs named like macOS processes, programs running from temporary or hidden folders, unsigned programs that keep a core busy, login items that run download scripts.
- **Cleaned with Lintless**: the Overview keeps the total freed, the number of cleanups and a breakdown by section.

### Everything else

- Every section can be turned off in Settings › Sections. A section that is off runs nothing.
- Quitting an app, force quitting a process, running an update or turning off a background item each asks for confirmation first.
- English and French.

## Safety

- Nothing is removed until you confirm, and the confirmation says what and how much.
- Files go to the Trash. Only removals done by a package manager or `simctl` are final, and Lintless says so first.
- A guard refuses to touch your home folder, its top folders, keychains, Mail, Messages, iCloud Drive, photo libraries, projects with a `.git` folder and anything outside your home except apps. It runs before every removal.
- Commands that need an administrator password go through the macOS password prompt. Lintless never sees your password, and it refuses any argument with shell characters.
- Lintless never empties the Trash.

## Privacy

- No account and no analytics.
- Network requests: the version check on GitHub, Apple's public catalog for App Store versions, the update feeds apps declare themselves, and PyPI or crates.io for pipx and Cargo tools. Only names and versions of apps and packages are sent, never anything about you. Each check can be turned off.
- The history agent runs every 5 minutes for a fraction of a second and writes to `~/Library/Application Support/Lintless`. Turning off history and the reminder removes it.

## Permissions

- **Full Disk Access**: optional. Without it Lintless can't measure Mail attachments, some app containers or what the Trash holds.
- **Notifications**: only for the weekly reminder.
- **Administrator password**: only when you click Read Again in Login Items, because macOS keeps that list private, and when a MacPorts update or cleanup runs.

## FAQ

**Is it safe to remove what Lintless selects?**
Yes for what is pre-selected: caches, logs and build folders that apps and tools rebuild on their own. Everything goes to the Trash first, so you can put it back. Large files, duplicates and old downloads are never selected for you.

**Why do caches come back after a cleanup?**
Apps rebuild them as you use them. That is normal, and a cleanup once a month is plenty. Use the reminder in Settings › General if you don't want to think about it.

**Why isn't Lintless on the App Store or in Releases?**
A cleaner needs to read Library folders and run tools like Homebrew, which the App Store sandbox forbids. Building it yourself means it is signed with your identity and you know exactly what runs.

**Why does Lintless ask for my password?**
Only for two things: reading the list of apps that open at login, which macOS keeps private, and MacPorts, which installs for all users. The prompt comes from macOS, and Lintless never sees the password.

**Does the history agent slow my Mac down?**
No. It wakes every 5 minutes, measures for a fraction of a second at low priority, then quits. Turn off history in Settings › Activity to remove it.

**Is Suspicious Activity an antivirus?**
No. It points out warning signs so you can look closer. macOS already checks apps with XProtect. If you don't recognize a program, look up its name and folder before removing it, or mark it with I Trust It.

**I don't use Homebrew. Does Lintless still work?**
Yes. Every package manager is optional. Lintless detects what is installed and leaves out the rest, in the app and in the settings.

**How do I uninstall Lintless?**
Turn off history and the reminder in Settings, quit the app, then move `Lintless.app` and `~/Library/Application Support/Lintless` to the Trash.

## Credits

Made by [tanukii](https://untanukii.tech) and [StevenTed](https://github.com/StevenTedYT).

If Lintless freed some space on your Mac, a ⭐ on the repo helps others find it.

## License

GPL-3.0. See [LICENSE](LICENSE).
