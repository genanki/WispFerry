![WispFerry](media/wispferry.png)

[中文](README.md) · [Request a game](https://github.com/genanki/WispFerry/issues/1) · [Test charts](playtests.md) · [Report an issue](https://github.com/genanki/WispFerry/issues/new?template=report.yml)

# WispFerry for Mac

WispFerry brings the games you have installed through the Windows version of Steam into a Mac library. It handles compatibility settings on Apple silicon so you can pick a game and launch it. You still choose your graphics settings in the game. Some games also open a publisher launcher.

## [Download Community 0.1.0 Beta for Apple silicon](https://raw.githubusercontent.com/genanki/WispFerry/main/Downloads/WispFerry-Community-0.1.0-arm64.dmg)

macOS 26.4 or later · [SHA-256](Downloads/WispFerry-Community-0.1.0-arm64.dmg.sha256) · [Launcher source](Sources/) · [Offline tests](Tests/)

1. Copy **WispFerry Community** to Applications. This build is ad hoc signed and has no Apple notarization. macOS may block it. Verify the source and checksum and read [Apple's guidance](https://support.apple.com/en-us/102445). You can also build from source.
2. First launch fetches [Mach9 0.4.0](https://github.com/athei/mach9/releases/tag/v0.4.0) from GitHub, checks SHA-256, and installs it automatically. Allow 126 MiB for the download and 3 GB of disk space before Steam and games.
3. Try Windows Minesweeper (试运行 Windows 扫雷) without an account, or choose 安装并打开 Windows Steam to install Steam from Valve. Sign in through Steam and install your games there.

The app has a Chinese UI and keeps its own data under `~/Library/Application Support/WispFerry Community/`. Back up saves before removing that folder. The download excludes third-party runtimes, games and personal-edition components.

We tested a clean runtime install, Windows Steam setup and the Minesweeper window on an M4 Mac. A separate test used the same launcher code to run a Windows SuperTuxKart 1.5 race. Paid Steam games and online anti-cheat support remain unverified in Community.

[Build and contribute](CONTRIBUTING.md) · [Help wanted](CHALLENGES.md) · [Join the discussion](https://github.com/genanki/WispFerry/issues/2) · [Commercial licensing](COMMERCIAL.md)

![WispFerry Beta library showing Fallout 4 selected and The Binding of Isaac: Rebirth](media/library.jpg)

<sub>WispFerry Beta 0.32.3 UI rendered offline with a sample library.</sub>

## Playtests on a Mac mini with M4 and 16 GB

These tests used personal development builds at different stages. Results apply to the scenes tested.

| Game | What happened |
| --- | --- |
| [Fallout 4](playtests.md#fallout-4) · 1080p | Loaded a save, walked around and moved the camera. The 29.78-second sample averaged **60.0 FPS** over 1,787 frames. |
| [The Binding of Isaac: Rebirth](playtests.md#the-binding-of-isaac-rebirth) · Repentance+ | Launched from Steam with mods enabled. The intro played normally and the character selection screen appeared. [View the screenshot](media/isaac.png). |

## Where help would make a difference

We need reproducible reports on three problems. Background helpers sometimes stay busy after a game closes. Riders Republic disconnected after about 4½ minutes in four runs, three showing BATTLEYE 9. We also need longer frame-time comparisons with graphics settings held constant. [Read the observations and pick a task](CHALLENGES.md).

On an Apple silicon Mac running macOS 26.4 or later with matching developer tools, run `make test` and `make preview` from the project root. No Steam login is needed. `make build` compiles the launcher. Run `make package` to build the app and DMG. Fork the repo and send a pull request to contribute.

The source is available under [PolyForm Noncommercial 1.0.0](LICENSE). For commercial use beyond the license, [contact the maintainer first](COMMERCIAL.md).

## What should I try next?

[Suggest a Windows Steam game](https://github.com/genanki/WispFerry/issues/1) or give an existing request a 👍. Your chip, memory and the scene you want tested are helpful. Please keep personal details and raw logs out of public comments.

WispFerry is an independent project. Games are purchased and installed separately. Game names, trademarks and cover art belong to their respective owners.
