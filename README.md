# Sexy Shell Config (SSC)

**Lower the learning curve, not the capabilities.**

A beautiful, powerful terminal — without the setup headache.

Made for beginners, students, vibe coders and anyone who wants a better
terminal out of the box.

Apple Silicon · Ubuntu/Debian x86-64 · WSL2 x86-64 · MIT

<!-- Real SSC hero screenshot goes here once supplied and reviewed. -->

## Zero prerequisites. One command.

On macOS, open Terminal or iTerm2. On Linux or WSL, open your Linux terminal.
Then paste:

```sh
bash -c "$(curl -fsSL https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh)"
```

No tools to install manually. SSC takes care of the dependencies.
Administrator permission may be required.

Choose **1) Install or update**, answer a few questions (Enter picks the
recommended answer), then run `exec zsh -l` as the installer shows you.

**[Review the installer](docs/INSTALLATION.md#review-the-installer-before-running-it)** ·
**[How installation and backups work](docs/INSTALLATION.md)**

## Why SSC

**Beautiful by default. Simple by design.**
A modern Zsh prompt, icons and a system overview, ready the moment the
installer finishes.

**Learn as you go.**
A short tip in every new terminal, `tips` for everything at a glance, smarter
navigation and shortcuts you can pick up one at a time.

**Safe to try.**
SSC backs up your existing shell configuration before replacing it and rolls
back shell configuration changes if you cancel. Already installed packages and
fonts may remain. `ssc-restore` brings your original shell configuration back.

**Apple Silicon native. No Rosetta required.**
Uses native Apple Silicon builds of its shell tools on supported Macs.

## What you get

- **Know where you are and see your Git status at a glance.** Powered by
  Powerlevel10k, with icons from the bundled MesloLGS NF font.
- **A system overview** (Fastfetch) and **one short startup tip** when a
  terminal opens.
- **Smarter commands:** `ls` with icons (eza), a `cd` that remembers folders
  (zoxide), and fuzzy search of your command history (fzf).
- **Suggestions as you type** from your command history, and **syntax
  highlighting** that helps you spot unknown commands and mistakes before
  running them.
- **Reminders** when you type a full command that has a shorter alias.
- **Terminal setup on a Mac:** the font in Apple Terminal, and a Sexy Shell
  Config profile in iTerm2.

## Try this first

| Try | What happens |
| --- | --- |
| **Ctrl+R** | Search your command history. Type a few letters, press Enter. |
| `cd my-app` | Jump to a folder you visited before, from anywhere. Visit it once first, for example `cd ~/Projects/my-app`. |
| **→** | Accept the faded suggestion from your history. |
| `tips` | See every alias, keyboard shortcut and setting that works on your computer. |
| `ec` | Edit your personal shell settings. SSC updates never overwrite them. |
| `ssc-restore` | Restore your original shell configuration. |

More in [Using SSC](docs/USAGE.md): all commands, extras, the editor choice,
fonts for other terminals and privacy.

## Compatibility

| System | Status |
| --- | --- |
| **macOS on Apple Silicon** (M1 or later) | Primary platform. Tested by hand on real Macs. |
| **Ubuntu** (x86-64) | Supported. Full installation tested in clean Ubuntu 24.04 containers. |
| **Ubuntu under WSL2** (x86-64) | Supported. Tested by hand on Ubuntu 26.04.1. For icons, [set the font in Windows Terminal](docs/USAGE.md#fonts-and-terminals). |
| **Debian** (x86-64) | Supported, covered by automated tests. |
| Intel Macs, ARM64 Linux, other distributions | Not supported. |

## Update and restore

- **Update:** `ssc-update` updates SSC to the latest release and keeps your
  choices and personal settings. It never runs in the background.
- **Cancel:** Ctrl+C, or X at a question, rolls back that attempt's shell
  configuration changes.
- **Restore:** `ssc-restore` returns to your original shell configuration. If
  the shell no longer starts, run
  `~/.local/share/ssc/installer/install.sh restore` from any terminal.

Every change is backed up in `~/SSC Backups`. Details:
[Installation, backups and recovery](docs/INSTALLATION.md).

## Safety and privacy

- Homebrew is installed only after macOS confirms Apple's notarization and
  Homebrew's signature. The SSC archive is checked against its SHA-256 before
  anything from it runs. [What these checks mean](docs/INSTALLATION.md#review-the-installer-before-running-it).
- SSC does not require changes to macOS security settings and does not store
  your password.
- SSC collects no telemetry of its own. Installation downloads software from
  third-party services. The optional `myip` command contacts api.ipify.org
  when you run it.

## How it was tested

SSC includes automated regression tests and has also been tested on real Macs,
Ubuntu containers and WSL2. Some paths, such as the final one-password order
on a clean Mac and the Command Line Tools error paths, are covered by automated
tests only. Debian has automated coverage but no practical test for v1.0.0.
See the full [testing scope](docs/TESTING.md).

If something does not work on your computer, please
[open an issue](https://github.com/Hype-Cloud/sexy-shell-config/issues).

## Documentation

- [Using SSC](docs/USAGE.md): commands, personal settings, extras, editor,
  fonts, privacy
- [Installation, backups and recovery](docs/INSTALLATION.md): what the
  installer does, reviewing it, manual installation, update, restore
- [How v1.0.0 was tested](docs/TESTING.md)
- [Development and releases](docs/DEVELOPMENT.md)
- [Changelog](CHANGELOG.md)

## License and credits

Project code is MIT licensed. The Powerlevel10k configuration derives from its
MIT-licensed template; see `LICENSE-powerlevel10k`. Oh My Zsh is MIT licensed.
Dependencies are installed independently from upstream, including the
GPL-3.0-only zsh-you-should-use plugin; see the upstream projects for their
licenses.

[MesloLGS NF](https://github.com/romkatv/powerlevel10k/blob/master/font.md) is
based on Jim Lyles's Bitstream typeface and his adaptation for Apple, with
further work by André Berg. Roman Perepelitsa patched the font for
Powerlevel10k using tools originally developed by Ryan L McIntyre and the
Nerd Fonts contributors. The four unmodified font files come from
[Powerlevel10k Media](https://github.com/romkatv/powerlevel10k-media/tree/145eb9fbc2f42ee408dacd9b22d8e6e0e553f83d)
and are distributed under [Apache 2.0](fonts/meslo/LICENSE). See the
[upstream copyright notice](fonts/meslo/UPSTREAM-NOTICE.txt).
