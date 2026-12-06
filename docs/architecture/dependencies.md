# Dependency manifest, ownership and observations

[Architecture overview](../ARCHITECTURE.md)

`dependencies.json` is the one reviewed list of what SSC pins or installs by name (issue #74). It ships in the release archive, so `get.sh` verifies it with everything else before anything reads it. `install.py` takes its Git pins, the Fastfetch `.deb` per CPU and its Homebrew and APT package names from it. `get.sh` runs before the archive is there and `get.ps1` runs on Windows without Python, so each keeps its own small table; `tests/test_dependencies.py` compares those with the manifest. Moving the values into the manifest changed none of them.

```mermaid
flowchart LR
    Manifest["dependencies.json in the verified archive"] --> Check{"dependencies.load: strict check"}
    Check -->|"passes"| Install["install.py: checkouts, Fastfetch .deb, Homebrew and APT names"]
    Check -->|"fails"| Refuse["install and update stop before any change"]
    Restore["restore and recover"] --> Without["run without the manifest"]
    Tests["tests/test_dependencies.py"] -->|"equal values"| GetSh["get.sh: Homebrew package, team ID, Python package"]
    Tests -->|"equal values"| GetPs1["get.ps1: WinGet packages"]
    Check --> Observe["dependencies.py observe: read-only report"]
```

## The manifest (schema 1)

| Key | Holds | Used by |
| --- | --- | --- |
| `checkouts` | `oh-my-zsh`, `powerlevel10k`, `fzf-legacy`: GitHub source, full commit, the commits SSC shipped earlier that it may replace (`replaces`), systems | `install.py` `install_pinned`, into SSC's data folder |
| `artifacts.fastfetch-deb` | Version, and per CPU (`x86_64`, `aarch64`) the release URL and SHA-256 | `install.py` `install_fastfetch_deb` |
| `packages.homebrew` | `required`, `tools` (`--with-tools`), `powershell` (`--powershell`) | `install.py` `install_brew_dependencies` |
| `packages.apt` | `required`, `tools` (`--with-tools`) | `install.py` `install_apt_dependencies` |
| `packages.winget.powershell` | ID, name, command, architectures, options, MSIX family | `get.ps1` `Get-SscPackageList` (its own copy) |
| `packages.winget.tools` | the same, for the optional tools of `get.ps1 -WithTools` | `get.ps1` `Get-SscExtraPackageList` (its own copy) |
| `bootstrap` | Homebrew's installer package URL and Developer ID team, the Python package for Homebrew and APT | `get.sh` (its own copy) |

`dependencies.load` accepts exactly this shape: every key at every level and no other, no key twice, the entry names `install.py` uses, 40-digit commits and 64-digit SHA-256 values in lower case, sources of the form `https://github.com/OWNER/REPO.git`, artifact URLs on GitHub whose path names the version, package names of letters, digits and `+._@-`, WinGet options of one word each, nothing listed twice (also across groups), no `NaN`, a regular file (not a link) of at most 64 KB. The manifest holds no command, path or download destination: what to run with a value stays in the code. A manifest that does not pass stops `install` and `update` before the lock, so nothing is created or changed; `restore` and `recover` never read it.

## Ownership

Two questions, answered apart: who manages the version, and who installed it. Installing a package through Homebrew, APT or WinGet does not make it SSC's.

| Kind | Examples | Version | Installed by | Removal |
| --- | --- | --- | --- | --- |
| SSC's own pins | Oh My Zsh; Powerlevel10k and the legacy fzf integration on Linux | The manifest's commit. A checkout at a commit in `replaces` that SSC made and nobody changed is replaced in the configuration transaction ([Replacing a pinned checkout](transactions-and-recovery.md#replacing-a-pinned-checkout)); any other is refused and left as it is | SSC, in its data folder | Restore leaves them and names the folder |
| Direct download, then a system package | The Fastfetch `.deb` where APT has no Fastfetch (Ubuntu 24.04) | Pinned version and SHA-256 until installed; then dpkg and the user | SSC, recorded as APT with `source: official .deb` | Listed like an APT package ([Cleanup](cleanup.md)) |
| Native packages | Homebrew formulae, APT packages, WinGet packages | The package manager and the user; SSC names no version | SSC only where its inventory records it | Listed, never removed by SSC |
| System prerequisites | Homebrew, Apple's Command Line Tools, Python for the installer, curl, CA certificates, WSL, App Installer | The system and the user | `get.sh` records Homebrew, the Command Line Tools and Python when it installed them | Listed; the installer's Python and Zsh are protected |
| The user's | PSFzf, Terminal-Icons, programs earlier on PATH | The user | The user | Never |
| Development | GitHub Actions (pinned by full commit), APM (#43), ShellCheck, gitleaks, Pester | Workflow files and lock files | CI only | Not in the archive |

## Where dependencies are used

| Where | Use |
| --- | --- |
| `get.sh` | Native ARM64 on a Mac; Homebrew's official package (latest release, checked for Apple notarization and Homebrew's Developer ID team before it runs); Command Line Tools through Apple's update service; Python 3.9 or later, installing `python3` with Homebrew or APT when missing; the release archive by its SHA-256. |
| `install.py` | Homebrew formulae and APT packages that are missing; Docker Desktop, `docker.io` and Compose with `--with-tools`; the system's Zsh, Git and curl where present on a Mac; the pinned checkouts; the Fastfetch `.deb`. |
| `powershell_setup.py` | `pwsh` on PATH (SSC never installs it); Oh My Posh from Homebrew on a Mac with `--powershell`. |
| `get.ps1` | WinGet packages by exact ID, native architecture and `--no-upgrade`, only for tools whose command is missing; program and MSIX architecture checks; App Installer registration; WSL. |
| `config/zshrc` | `fzf --zsh`, else the legacy checkout or the distribution's files; `zoxide init zsh`; `eza --icons=always` with a fallback for options it does not know; Fastfetch with SSC's configurations; Powerlevel10k from Homebrew or the checkout; plugins from Homebrew or `/usr/share`; Oh My Zsh from SSC's data folder. |
| `config/powershell/profile.ps1` | `oh-my-posh init pwsh`, `zoxide init powershell`, PSFzf and Terminal-Icons where installed, eza and Fastfetch where on PATH; each only when present. |
| `cleanup.py` | What SSC installed (`inventory.json`), not versions. |
| CI | Real installations on macOS 15 (ARM64) and in Ubuntu 24.04, Ubuntu 26.04 and Debian 13 containers on x86-64 and ARM64; real WinGet on Windows x64 and ARM64 runners. |

## Known-good, supported, latest, installed

- **Known-good** is an exact version tested on a stated system, with evidence. SSC has that only for its pins: every CI installation fetches the checkouts at their commits and, on Ubuntu 24.04, installs the Fastfetch `.deb` for its CPU. Since #74 each CI installation prints `tests/check_dependencies.py`'s observation, so the native package versions a run used are in its log. The manifest records no known-good version for native packages; one CI run is not a claim about other dates or systems.
- **Supported** is what the documentation says: the systems and CPUs in [Installation](../INSTALLATION.md). No version range is claimed for package-manager tools; the [capability checks](#capability-checks) test whether SSC's use works with the version found.
- **Latest available** is not tracked by SSC.
- **Installed** is what `dependencies.py observe` reports on a computer.

| Mapping | Checked by |
| --- | --- |
| Checkouts | Every CI installation (`tests/check_dependencies.py`); `fzf-legacy` only where fzf has no `--zsh` (Ubuntu 24.04) |
| Fastfetch `.deb`, x86-64 and ARM64 | CI on Ubuntu 24.04, x86-64 and ARM64 |
| Homebrew `required` | CI on macOS 15; the manual "Bootstrap on macOS without Homebrew" workflow from a Mac without Homebrew |
| APT `required` | CI on Ubuntu 24.04, Ubuntu 26.04 and Debian 13, x86-64 and ARM64 |
| WinGet packages | The native PowerShell 7 jobs on `windows-2025` (x64) and `windows-11-arm` (ARM64) with real WinGet; eza is x64 only |
| Homebrew and APT `tools`, Homebrew `powershell` (Oh My Posh) | Not installed in CI; unit tests with simulated package managers only |
| Bootstrap values | `tests/test_dependencies.py` against `get.sh`; the bootstrap workflow above and `tests/test_get.py` |

## Installing only what is missing

- **Homebrew:** `install_brew_dependencies` passes `brew install` only the formulae `brew list --formula` does not list, without `brew update`, an outdated query or an upgrade. `HOMEBREW_NO_UPGRADE`, set before #74, is not a Homebrew setting (Homebrew 7.0's `env_config.rb` has none); the default path now sets the documented `HOMEBREW_NO_INSTALL_UPGRADE`, so `brew install` also leaves alone a formula named by an alias. Homebrew may still upgrade an outdated dependency of a formula it installs, as that formula requires. `--with-tools` updates Homebrew's index and upgrades the selected formulae that are outdated, on purpose.
- **APT:** `dpkg-query` decides what is missing; `apt-get install --no-install-recommends` gets only those names. APT's solver may still upgrade a library they need.
- **WinGet:** `get.ps1` installs only tools whose command it did not find, with `--no-upgrade`: WinGet otherwise upgrades a package that is installed but not on PATH. The native Windows jobs ask the real WinGet again for a package it installed and expect "already installed".

## Capability checks

After the dependency step of `install` and `update`, also with `--skip-deps`, and before the shell configuration is written, `dependencies.check` looks at what the new shell will find (issue #75). It uses the PATH Zsh starts with (on a Mac Homebrew's folders first, as `~/.zprofile` puts them, then the installer's), runs only fixed commands without a shell, each with a scratch `HOME` and working folder, no input and a 15-second limit, and reads no startup file of the user's. Together they take a fraction of a second.

| Tool | Check | When it fails |
| --- | --- | --- |
| Zsh | `zsh -f -c 'print -r -- $ZSH_VERSION'` prints a version | Required: the installer stops and the shell configuration is not written |
| fzf | `fzf --zsh` prints its integration; else, on Linux, SSC's pinned copy or the distribution's `key-bindings.zsh`, in `config/zshrc`'s order | Ctrl+T and Ctrl+R are named as not working |
| zoxide | `zoxide init zsh` prints its code | `z` is named as not working |
| eza | `eza --icons=always -d .` succeeds | Named; `ls` falls back to the plain `ls` as before |
| Fastfetch | SSC's own setting file (`linux.jsonc`, `compact.jsonc` on a Mac) with `--format json` gives JSON | The overview is named as not working, with `status off` as a way to stop it |
| PowerShell 7, only with the PowerShell target | `pwsh -NoProfile -NonInteractive -Command '$PSVersionTable.PSVersion.ToString()'` prints a version | Named; the profile step runs the same `pwsh` and leaves the profile as it is when it does not start |
| Oh My Posh, only with the PowerShell target | `oh-my-posh init pwsh --config` SSC's theme `--print` prints a script | Named; PowerShell keeps its own prompt (the profile's own fallback) |

Each tool's version comes from its `--version`, and its CPU from its program header: a build for another CPU is named as running emulated. An exit code 0 without the expected output counts as a failure, and a command that does not finish in time too. Nothing is installed or upgraded because of a check, and a missing optional tool keeps the shell's existing fallbacks. The installer prints one line for each part that will not work, with what to do. An optional tool that is installed but fails its check (it would break `cd`, `ls` or every startup) is also written to `integrations-off` in SSC's data folder, with its real path and modification time. `config/zshrc` reads that file only when it exists, and leaves that integration and its tips off while the program is unchanged; an updated or replaced program is used again, and the next check that finds everything working removes the file. The result, without paths, goes to `capabilities.json` in SSC's data folder with its time; `observe` shows it as `last_check`. Restore and recover never run or read it.

Limits: the check sees the PATH the installer and Homebrew give, not folders that `~/.zshrc.local` adds later; it does not cover the PowerShell 7 target, whose prompt note is in `powershell_setup.py`; and it claims no version range, only whether SSC's use works with the version found.

## Observation

`python3 dependencies.py observe` (in a checkout, or `~/.local/share/ssc/installer/` after an installation) prints JSON: the last capability check, each checkout against its pin (`pinned`, `earlier` for a commit in `replaces`, `different`, `absent`, `link` or `unknown`), each package's installed version and whether SSC's inventory records installing it, the Fastfetch `.deb`, and for Zsh, Git, curl, fzf, eza, zoxide, Fastfetch, Python, `pwsh` and Oh My Posh where the command comes from (`homebrew`, `system`, `local`, `home`, `snap`, `other`) and the CPUs its program header names. It reads files and Homebrew's `opt` links, and on Linux asks `dpkg-query`; it runs none of the tools, uses no network, writes nothing, keeps nothing and prints no path. Without a readable inventory, "installed by SSC" is `null` (unknown), not `false`. Observations are not cleanup records and change no removal decision.

## Changing a value

Change it in `dependencies.json` only, in a reviewed PR of its own with the upstream release, the new commit or checksum and CI evidence, and change `test_the_values_are_the_ones_ssc_used_before_the_manifest` on purpose. Tests fail when `get.sh` or `get.ps1` no longer match.

For a new checkout pin, put the commit SSC shipped until then into that checkout's `replaces` and the new one into `commit`. Keep every earlier commit a release shipped in `replaces`, so a computer that skipped a release is replaced too. A checkout at a commit that is not listed is refused, never reset. v0.1.0 to v1.1.0 shipped the same three commits as today, so `replaces` is empty until the first bump.
