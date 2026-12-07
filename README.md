# Sexy Shell Config

**Lower the learning curve, not the capabilities.**

SSC sets up Zsh, the prompt, fonts and a collection of command-line tools in one go. Use the terminal without having to configure it first.

**macOS (Apple Silicon)** · **Ubuntu / Debian** · **WSL2**

![SSC on macOS: Fastfetch, a startup tip and the Powerlevel10k prompt](assets/screenshots/macos-dark.png)

## Zero prerequisites. One command.

Open Terminal or iTerm2 on macOS, or your Linux terminal (inside WSL if you're on Windows; or use the [Windows installer](docs/INSTALLATION.md#windows) from PowerShell, which also sets up PowerShell 7):

```sh
bash -c "$(curl -fsSL https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh || echo exit 1)"
```

Choose **1) Install or update**, answer the setup questions, then run `exec zsh -l` when prompted. SSC handles Homebrew or APT, missing Python and shell dependencies. The bootstrap needs Bash, curl, internet access and administrator permissions when required. If the download fails, curl says why and the command ends with an error, without running anything.

You can choose Nano as your default terminal editor. On macOS, SSC can configure Apple Terminal's font and optionally set up iTerm2, Apple's Command Line Tools and [Touch ID for sudo](docs/USAGE.md#touch-id-for-sudo-macos). Where PowerShell 7 is installed, SSC can [set it up too](docs/INSTALLATION.md#powershell-7-macos-and-linux); Zsh stays your shell. Your existing shell configuration is backed up before it is replaced.

[Review the installer first](docs/INSTALLATION.md#review-the-installer-before-running-it) · [Installation and recovery details](docs/INSTALLATION.md)

<details>
<summary>Watch the installation</summary>

https://github.com/user-attachments/assets/c6b0b711-81d7-4d02-a18b-e1de15058f0e

*Recorded on a machine with SSC already installed. First-time installs may include more prompts and dependency downloads.*

</details>

## What's included

- **Powerlevel10k + Oh My Zsh** — a configured Zsh environment with a prompt that shows your location and Git status. MesloLGS NF fonts included.
- **Fastfetch** — a system overview that adapts to the width of your terminal.
- **zoxide** — smarter directory navigation based on the folders you visit.
- **fzf** — interactive fuzzy search for your command history and files.
- **eza** — modern file listings with file and folder icons.
- **Autosuggestions, syntax highlighting and tab completion** — see suggestions from your history, spot unknown commands and complete paths as you type.
- **SSC's own help and shortcuts** — type `tips` or `aliases` instead of memorizing everything. A short tip appears each time you open Zsh.

## Try it out

| Try | What it does |
| --- | --- |
| `Ctrl+R` | Find a command you ran earlier. |
| `Ctrl+T` | Find a file and insert its path. |
| `cd my-app` | Jump to a folder you've visited before. |
| `zi` | Pick a remembered folder from a list. |
| `→` | Accept the faded suggestion from your history. |
| `ls` | List files and directories with icons. |
| `o .` | Open the current folder in your file manager. |
| `browse example.com` | Open a website in your browser. |
| `Ctrl+L` | Clear the screen. |

### Aliases and built-in help

Type `tips` for the available commands, keyboard shortcuts and settings, or `aliases` for just the shortcut table.

![SSC tips: aliases, keyboard shortcuts, navigation, configuration and recovery commands](assets/screenshots/tips.png)

### A terminal that fits your window

**Beautiful by default. Simple by design.** Fastfetch switches between compact and detailed views as the terminal width changes. SSC also works with light terminal themes.

<details>
<summary>Compact view, detailed Fastfetch and light theme</summary>

<p><b>Narrow window</b></p>
<img src="assets/screenshots/macos-compact.png" alt="Compact Fastfetch in a narrow terminal window">

<p><b>Wide window (excerpt)</b></p>
<img src="assets/screenshots/macos-full.png" alt="Detailed Fastfetch system overview, cropped to omit the local IP address">

<p><b>Light theme</b></p>
<img src="assets/screenshots/macos-light.png" alt="SSC running in the built-in macOS Terminal with a light background">

</details>

## Compatibility

**Apple Silicon native. No Rosetta required.**

SSC sets up native Homebrew (`/opt/homebrew`) and configures Zsh to prefer it for future `brew install` commands, leaving any existing Intel Homebrew (`/usr/local`) untouched.

| Platform | Support / testing |
| --- | --- |
| macOS, M1 or newer | Primary platform; tested on real Macs running macOS 26.1 and 27. |
| Ubuntu x86-64 | Full installation tested on clean Ubuntu 24.04 containers. |
| Ubuntu under WSL2 x86-64 | Tested on Ubuntu 26.04.1 over SSH. |
| Debian x86-64 (including WSL2) | Supported APT path; automated coverage, not practically tested for v1.0.0. |
| Ubuntu and Debian ARM64 | Automated installation tests in Ubuntu 24.04 and 26.04 and Debian 13 containers on native ARM64; not tested by hand or under WSL2. |
| Windows x64 and ARM64 (`get.ps1`: PowerShell 7, WSL2) | Automated tests on GitHub-hosted Windows runners with real WinGet and WSL2; not yet tested on a real computer. |

Intel Macs, 32-bit systems and other Linux distributions are not supported. For WSL or other terminal apps, [set the MesloLGS NF font](docs/USAGE.md#fonts-and-terminals) to display icons correctly.

## Commands, settings and recovery

| Command | Purpose |
| --- | --- |
| `myip` | Show your local and public IP addresses (public IP via api.ipify.org). |
| `ec` | Edit `~/.zshrc.local`. Your settings take precedence and survive updates. |
| `status off` / `status on` | Hide or show the startup system overview. |
| `tips off` / `tips on` | Hide or show startup tips independently. |
| `ssc-update --extras` | Enable optional shortcuts for Docker, LazyGit and other tools. |
| `reload` | Restart Zsh after changing settings. |
| `ssc-update` | Update SSC when you choose to. A short startup notice says when a new release is out; `ssc update notify off` turns it off. |
| `ssc-restore` | Restore your original shell configuration. |
| `ssc touch-id on` / `off` | Use Touch ID for sudo on a Mac, or stop using it. Your password keeps working ([details](docs/USAGE.md#touch-id-for-sudo-macos)). |
| `ssc update --powershell` / `--no-powershell` | Set up SSC's prompt and shortcuts in PowerShell 7 too, where it is installed, or take them out again ([details](docs/INSTALLATION.md#powershell-7-macos-and-linux)). |
| `ssc shell pwsh` / `ssc shell zsh` | Switch this tab between Zsh and PowerShell 7 and back, without stacking shells ([details](docs/USAGE.md#switching-between-zsh-and-powershell-7-macos-linux)). |
| `ssc default-shell pwsh` / `zsh` / `restore` | Choose the shell new Apple Terminal tabs open ([details](docs/USAGE.md#choosing-the-shell-for-new-tabs-apple-terminal)). |

Already have aliases in your `~/.zshrc`? The first installation offers to keep them ([details](docs/USAGE.md#your-aliases-from-before-ssc)).

SSC's configuration and maintenance commands also work as `ssc COMMAND` (`ssc tips`, `ssc edit`, `ssc update`, …); `ssc help` lists them. SSC never takes a name that your aliases, functions, plugins or installed programs already use: the `ssc` form keeps working instead, and when `ssc` itself belongs to another program, `sexy-shell-config` does ([details](docs/USAGE.md#ssc-commands)).

**Changed your mind?** Backups are stored locally in `~/SSC Backups`. Cancellation rolls back shell configuration changes (not what the installer set up before them, such as Homebrew or Python); `ssc-restore` restores the configuration from before your first SSC installation. Installed packages and fonts stay; restore lists the ones SSC installed, with commands to remove them yourself.

If Zsh no longer starts, you can restore offline from another shell:

```sh
~/.local/share/ssc/installer/install.sh restore
```

[All settings and commands](docs/USAGE.md) · [Backups, rollback and restore](docs/INSTALLATION.md#backups)

## Safety and testing

[![CI](https://github.com/Hype-Cloud/sexy-shell-config/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Hype-Cloud/sexy-shell-config/actions/workflows/ci.yml?query=branch%3Amain)
[![Release](https://github.com/Hype-Cloud/sexy-shell-config/actions/workflows/release.yml/badge.svg)](https://github.com/Hype-Cloud/sexy-shell-config/actions/workflows/release.yml)
[![Telemetry: none](https://img.shields.io/badge/telemetry-none-brightgreen)](docs/USAGE.md#privacy)
[![Checksums: SHA-256](https://img.shields.io/badge/checksums-SHA--256-blue)](docs/INSTALLATION.md#review-the-installer-before-running-it)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

No SSC telemetry; the daily update check asks GitHub only for the latest release's version and can be turned off. Homebrew's signature and notarization are checked, and the SSC archive is verified before execution. See [installation and privacy details](docs/INSTALLATION.md) and [privacy notes](docs/USAGE.md#privacy).

Tested on real Apple Silicon Macs, Ubuntu containers and WSL2. Some paths have automated coverage only; see the [full testing record and limitations](docs/TESTING.md).

[Report an issue](https://github.com/Hype-Cloud/sexy-shell-config/issues)

## Documentation

[Usage](docs/USAGE.md) · [Installation](docs/INSTALLATION.md) · [Testing](docs/TESTING.md) · [Development](docs/DEVELOPMENT.md) · [Changelog](CHANGELOG.md)

## License and credits

SSC is [MIT licensed](LICENSE). Its Powerlevel10k configuration derives from the MIT-licensed template ([license](LICENSE-powerlevel10k)). Oh My Zsh is MIT licensed. Dependencies are installed independently from upstream, including the GPL-3.0-only zsh-you-should-use plugin; see each upstream project's license. Test inputs adapted from other projects are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

[MesloLGS NF](https://github.com/romkatv/powerlevel10k/blob/master/font.md) is based on Jim Lyles's Bitstream typeface and his adaptation for Apple, with further work by André Berg. Roman Perepelitsa patched the font for Powerlevel10k using tools originally developed by Ryan L McIntyre and the Nerd Fonts contributors. The four unmodified font files come from [Powerlevel10k Media](https://github.com/romkatv/powerlevel10k-media/tree/145eb9fbc2f42ee408dacd9b22d8e6e0e553f83d) and are distributed under [Apache 2.0](fonts/meslo/LICENSE). See the [upstream copyright notice](fonts/meslo/UPSTREAM-NOTICE.txt).
