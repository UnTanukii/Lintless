# Lintless

A free Mac app that frees up space and shows what slows your Mac down.

![Lintless overview](docs/screenshots/lintless-en-dark.webp)

| Clean up developer files | Check your battery | Update everything in one place |
| --- | --- | --- |
| ![Developer](docs/developer.webp) | ![Battery](docs/battery.webp) | ![Updates](docs/updates.webp) |

## What it does

| | |
| --- | --- |
| **Frees up space** | Removes caches, logs, old downloads and big files you forgot about. |
| **Cleans up after coding** | Finds `node_modules` and build folders of old projects. They come back with one command if you need them. |
| **Uninstalls apps fully** | Removes the app and every file it left behind. You choose what goes. |
| **Keeps things up to date** | Lists updates for macOS, the App Store, your apps and your developer tools. |
| **Watches your battery** | Shows its health and gives tips to make it last. |
| **Shows what uses your Mac** | Which apps use the most battery, memory and internet, today or over the week. |
| **Spots strange programs** | Flags programs that act oddly, like a hidden crypto miner. |

Everything you remove goes to the Trash first. Nothing is deleted until you click and confirm.

## Install

Lintless isn't on the App Store. You build it yourself in a minute, so you know exactly what runs on your Mac.

You need **macOS 26** or later and Xcode (Apple's free developer app, from the App Store).

```bash
git clone https://github.com/UnTanukii/Lintless.git
cd Lintless
make run
```

The app opens and a short assistant helps you set it up. To keep it, move `build/Lintless.app` to your Applications folder.

**To update**, Lintless tells you when a new version is out. Then run:

```bash
git pull
make run
```

## How to use it

1. Click **Scan My Mac** on the Overview.
2. Open a section in the sidebar to see what it found.
3. Check what you want to remove, then click **Move to Trash**.

Not sure what a section does? Click the 💡 at the top left of it.

## Works with your tools

If you code, Lintless also handles these package managers (tools that install software for you from the Terminal). It only uses the ones you have. The others are hidden.

| Tool | What it is | What Lintless does |
| --- | --- | --- |
| Homebrew | Installs Mac apps and tools | Updates, removes old versions |
| MacPorts | An older Homebrew alternative | Updates, removes old versions |
| Nix | Installs exact versions of tools | Updates, removes unused packages |
| npm, pnpm | Install JavaScript tools | Updates global packages, clears caches |
| pipx | Installs Python tools | Updates |
| Cargo | Installs Rust tools | Updates, clears caches |

## FAQ

**Can Lintless break my Mac?**
No. It never touches system files, your documents, photos or passwords. Everything goes to the Trash first, so you can put it back.

**Why do caches come back?**
Apps rebuild them as you use them. That's normal. Cleaning once a month is enough.

**Why does it ask for my password?**
Rarely: to read the apps that open at login, and for MacPorts. The prompt comes from macOS, and Lintless never sees your password.

**Does it run all the time?**
No. If you turn on history, a tiny helper measures your apps every 5 minutes for a split second, then stops. You can turn it off in Settings.

**Is it an antivirus?**
No. It points out programs that look odd so you can check them. Your Mac already has a built-in antivirus called XProtect, which runs on its own.

**Does it send my data anywhere?**
No. No account, no tracking. It only asks the App Store, GitHub and package sites for the latest version numbers.

**I don't code. Is it still useful?**
Yes. Cleaning, apps, updates, battery and activity work for everyone. Developer sections can be turned off.

**How do I remove Lintless?**
Turn off history in Settings, quit the app, then move it to the Trash along with `~/Library/Application Support/Lintless`.

## Credits

Made by [tanukii](https://untanukii.tech) and [StevenTed](https://github.com/StevenTedYT).

If Lintless helped you, a ⭐ on the repo helps others find it.

## License

GPL-3.0, free to use and modify. See [LICENSE](LICENSE).
