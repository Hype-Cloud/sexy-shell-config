# SSC architecture

[Development and releases](DEVELOPMENT.md) · [Design principles](../DESIGN_PRINCIPLES.md)

Source baseline [`dbfe8db`](https://github.com/Hype-Cloud/sexy-shell-config/commit/dbfe8dba0ce8ed4f689c4b43e3476e8c345e3d9a) (PR #36, on top of `main` with Touch ID for sudo, #37).

Sexy Shell Config installs and maintains a Zsh configuration for Apple Silicon macOS and 64-bit Ubuntu and Debian (x86-64 or ARM64), including WSL. Bash handles bootstrap, Python handles installation and recovery, and Zsh runs the installed configuration. The package managers and terminal apps retain responsibility for their own packages and preferences. On Windows, a PowerShell installer (`get.ps1`, issues #6 and #38, attached to each release from v1.2.0 on) configures what the user picks from a numbered list: PowerShell 7 on Windows itself, with native WinGet packages and SSC's PowerShell profile, and Zsh in WSL2 distributions, where it hands over to the same `get.sh`. It runs on x86-64 and ARM64 Windows.

## Components and data flow

```mermaid
flowchart TD
    Release["GitHub release assets"] -->|"Rendered script and matching archive"| Bootstrap["Release bootstrap · get.sh"]
    Release -->|"Rendered script, pinned to get.sh and the archive"| WinBoot["Windows bootstrap · get.ps1"]
    WinBoot -->|"WSL2 distribution, then pinned get.sh in the same console"| Bootstrap
    WinBoot -->|"Opt-in fonts and Terminal fragment, own record and -Restore"| WinParts["Windows user settings · fonts, Windows Terminal, RunOnce"]
    WinBoot -->|"PowerShell 7 target: native packages via WinGet, profile block"| WinPwsh["PowerShell 7 on Windows · config/powershell"]
    Bootstrap -->|"macOS opt-in, in the Homebrew or CLT sudo window"| TouchID["Touch ID for sudo · touch_id.sh"]
    Installer -->|"--touch-id; restore leaves it on and names the off command"| TouchID
    Bootstrap -->|"Selected options and verified installer payload"| Installer["Installer · install.py"]
    Local["Local entry point · install.sh"] -->|"Checkout or retained installer"| Installer
    Bootstrap -->|"Native bootstrap tools"| Platform["Platform tools · Homebrew, APT, upstream Git"]
    Installer -->|"Shell dependencies"| Platform
    Installer -->|"Managed files from config/"| Shell["Zsh configuration"]
    Installer -->|"--powershell: SSC's profile files and a profile block, in the same journal"| UnixPwsh["PowerShell 7 on macOS and Linux · powershell_setup.py"]
    Installer -->|"Manage manifest, journal and backups"| State["SSC state and configuration backups"]
    Bootstrap -->|"Retain installer and record release version"| State
    Installer -->|"macOS setup and restore"| Terminal["Terminal integration · terminal_setup.py"]
    Installer -->|"Install inventory and restore report"| Cleanup["Cleanup · cleanup.py"]
    Terminal -->|"Record installed fonts and cask"| Cleanup
    Platform -->|"Commands, plugins and theme"| Shell
    State -->|"Version metadata and retained installer"| Shell
```

- [`get.sh`](../get.sh) prepares prerequisites and verifies the archive before handing over to [`install.py`](../install.py). [`install.sh`](../install.sh) is the local entry point for a checkout, extracted release or retained copy. An explicit `ssc update` fetches the latest release bootstrap. `ssc restore` uses the retained installer offline.
- The installer writes managed files from [`config/`](../config/) into the user's home directory. [`config/zprofile`](../config/zprofile) and [`config/zshrc`](../config/zshrc) use [`ssc-brew.zsh`](../config/ssc-brew.zsh) for native Homebrew integration. The Zsh configuration loads the available tools and the user's `~/.zshrc.local`.
- Installer state lives in `${XDG_DATA_HOME:-$HOME/.local/share}/ssc` (the **SSC data directory** in these pages). The managed-file manifest, first-install originals, recovery journal, dependency inventory and update cache serve different operations. Timestamped configuration backups live in `~/SSC Backups`.
- [`powershell_setup.py`](../powershell_setup.py) plans the opt-in PowerShell 7 target on macOS and Linux: SSC's profile files in the SSC data directory and a marked block in `$PROFILE.CurrentUserAllHosts`, as ordinary journaled changes of `install.py`. `pwsh` places the block with `get.ps1`'s own functions ([`powershell_block.ps1`](../powershell_block.ps1)) on a copy; Python removes it, so restore needs no `pwsh`.
- [`touch_id.sh`](../touch_id.sh) is SSC's only code that reads or changes PAM: one marked line in `/etc/pam.d/sudo_local`, turned on and off with `ssc touch-id`. It is a system setting outside the shell configuration, so `restore` does not change it.
- [`get.ps1`](../get.ps1) asks before each Windows change: WSL itself (`wsl.exe` requests administrator rights), a distribution, a one-time continuation after restart in the per-user RunOnce key, the missing PowerShell 7 tools (one list, installed with WinGet), the fonts and a Windows Terminal fragment per environment. Its own `-Restore` undoes only these Windows parts and lists the WinGet packages it installed; inside Linux, SSC's normal restore applies.
- Package and system-tool changes go through the native package managers or Apple's installers. SSC writes its shell configuration as the user, and the installer preserves the user's login-shell setting. The one exception is a WSL distribution that `get.ps1` sets up from its first run, where Zsh becomes the new account's login shell ([first run](architecture/platform-and-dependencies.md)).

## Detailed architecture

Start with the rows whose source paths changed. Shared modules can affect
several pages. Each page links to its implementation and relevant tests.
See [Maintaining architecture diagrams](DEVELOPMENT.md#maintaining-architecture-diagrams)
for the review steps.

| Area | Behavior to review | Primary source paths |
| --- | --- | --- |
| [Platform detection and dependencies](architecture/platform-and-dependencies.md) | Architecture checks, native prerequisites, dependency sources, the PowerShell 7 target, the Windows WSL handoff and a new distribution's first run | `get.sh`, `get.ps1`, `wsl/first-run.sh`, `install.sh`, `install.py`, `powershell_setup.py`, `touch_id.sh` |
| [Dependency manifest](architecture/dependencies.md) | Pins and package names in `dependencies.json`, the strict check, ownership, call sites, what is verified, missing-only installs and the read-only observation | `dependencies.json`, `dependencies.py`, `install.py`, `get.sh`, `get.ps1`, `tests/check_dependencies.py` |
| [Transactions and recovery](architecture/transactions-and-recovery.md) | Backups, journal scope, rollback, offline restore and what restore leaves (Touch ID, Windows parts) | `get.sh`, `get.ps1`, `install.py`, `powershell_setup.py`, `terminal_setup.py`, `touch_id.sh` |
| [Terminal integration](architecture/terminal-integration.md) | Font files, Apple Terminal profiles, iTerm2 preferences, the Windows Terminal fragment and VS Code's terminal font | `get.sh`, `get.ps1`, `install.py`, `terminal_setup.py`, `vscode_font.py`, `macos/terminal-font.applescript` |
| [Cleanup](architecture/cleanup.md) | Install inventory, adapter contract and optional removal instructions | `cleanup.py`, `get.sh`, `install.py`, `terminal_setup.py` |
| [Release pipeline](architecture/release-pipeline.md) | CI (macOS, Linux, Windows), Windows WSL2 integration, archive and checksum verification, draft and publication | `.github/workflows/`, `get.sh`, `get.ps1`, `tests/windows/` |
| [Shell startup and command registration](architecture/shell-startup.md) | Loading order, command namespace and shortcut ownership | `config/zprofile`, `config/zshrc`, `config/ssc-brew.zsh`, `config/extras.zsh`, `config/tips.zsh` |
| [Alias import](architecture/alias-import.md) | Static parsing, conflict resolution and restore | `alias_import.py`, `install.py`, `config/zshrc` |
| [Update notifications](architecture/update-notifications.md) | Startup cache, background checks, manual checks and preferences | `config/zshrc`, `get.sh`, `install.py` |

For contributor conventions and release commands, see [Development and releases](DEVELOPMENT.md). For user-facing behavior and recovery commands, see [Installation, backups and recovery](INSTALLATION.md) and [Using SSC](USAGE.md).
