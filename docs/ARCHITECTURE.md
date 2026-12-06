# SSC architecture

[Development and releases](DEVELOPMENT.md) · [Design principles](../DESIGN_PRINCIPLES.md)

Source baseline [`9f385ab`](https://github.com/Hype-Cloud/sexy-shell-config/commit/9f385abaec04232367291853a16aad26251ae712) on `main`.

Sexy Shell Config installs and maintains a Zsh configuration for Apple Silicon macOS and 64-bit Ubuntu and Debian (x86-64 or ARM64), including WSL. Bash handles bootstrap, Python handles installation and recovery, and Zsh runs the installed configuration. The package managers and terminal apps retain responsibility for their own packages and preferences.

## Components and data flow

```mermaid
flowchart TD
    Release["GitHub release assets"] -->|"Rendered script and matching archive"| Bootstrap["Release bootstrap · get.sh"]
    Bootstrap -->|"Selected options and verified installer payload"| Installer["Installer · install.py"]
    Local["Local entry point · install.sh"] -->|"Checkout or retained installer"| Installer
    Bootstrap -->|"Native bootstrap tools"| Platform["Platform tools · Homebrew, APT, upstream Git"]
    Installer -->|"Shell dependencies"| Platform
    Installer -->|"Managed files from config/"| Shell["Zsh configuration"]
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
- Package and system-tool changes go through the native package managers or Apple's installers. SSC writes its shell configuration as the user, and the installer preserves the user's login-shell setting.

## Detailed architecture

Start with the rows whose source paths changed. Shared modules can affect
several pages. Each page links to its implementation and relevant tests.
See [Maintaining architecture diagrams](DEVELOPMENT.md#maintaining-architecture-diagrams)
for the review steps.

| Area | Behavior to review | Primary source paths |
| --- | --- | --- |
| [Platform detection and dependencies](architecture/platform-and-dependencies.md) | Architecture checks, native prerequisites and dependency sources | `get.sh`, `install.sh`, `install.py` |
| [Transactions and recovery](architecture/transactions-and-recovery.md) | Backups, journal scope, rollback and offline restore | `get.sh`, `install.py`, `terminal_setup.py` |
| [Terminal integration](architecture/terminal-integration.md) | Font files, Apple Terminal profiles and iTerm2 preferences | `get.sh`, `install.py`, `terminal_setup.py`, `macos/terminal-font.applescript` |
| [Cleanup](architecture/cleanup.md) | Install inventory, adapter contract and optional removal instructions | `cleanup.py`, `get.sh`, `install.py`, `terminal_setup.py` |
| [Release pipeline](architecture/release-pipeline.md) | CI, archive and checksum verification, draft and publication | `.github/workflows/`, `get.sh` |
| [Shell startup and command registration](architecture/shell-startup.md) | Loading order, command namespace and shortcut ownership | `config/zprofile`, `config/zshrc`, `config/ssc-brew.zsh`, `config/extras.zsh`, `config/tips.zsh` |
| [Alias import](architecture/alias-import.md) | Static parsing, conflict resolution and restore | `alias_import.py`, `install.py`, `config/zshrc` |
| [Update notifications](architecture/update-notifications.md) | Startup cache, background checks, manual checks and preferences | `config/zshrc`, `get.sh`, `install.py` |

For contributor conventions and release commands, see [Development and releases](DEVELOPMENT.md). For user-facing behavior and recovery commands, see [Installation, backups and recovery](INSTALLATION.md) and [Using SSC](USAGE.md).
