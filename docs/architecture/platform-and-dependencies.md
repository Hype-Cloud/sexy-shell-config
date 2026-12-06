# Platform detection and dependencies

[Architecture overview](../ARCHITECTURE.md)

`get.sh` validates the OS and CPU before preparing a working Python 3.9+. On Linux, `install.py` also requires a 64-bit Python, which rules out a 32-bit system on a 64-bit kernel, and makes the distribution decision by reading `ID` from `/etc/os-release`. It identifies WSL from the kernel release and uses the same Linux dependency path. A checkout starts at `install.sh`, which selects Python and delegates to the same installer. Both Bash entry points can relaunch under native ARM64 on an Apple Silicon Mac running under Rosetta.

```mermaid
flowchart TD
    Start["Start release get.sh"] --> Host{"Supported OS and CPU?"}
    Host -->|"Apple Silicon macOS"| Native["Use native ARM64 Bash"]
    Host -->|"x86-64 or ARM64 Linux"| Archive
    Host -->|"Other"| Stop["Stop with an error"]
    Native --> Archive["Download and verify the SSC archive"]
    Archive --> Restore{"macOS install or update?"}
    Restore -->|"Yes"| TouchID["Offer Touch ID for sudo (first install, optional)"]
    TouchID --> Brew["Use native Homebrew or install its verified package"]
    Restore -->|"No: restore or Linux"| Python["Find or install working Python (Linux: reuse or offer APT)"]
    Brew --> Python
    Python --> Detect{"install.py detect_platform"}
    Local["Run local install.sh with Python"] --> Detect
    Detect -->|"Unsupported OS, CPU or distribution"| Stop
    Detect -->|"Restore or recover"| LocalOnly["Run the selected local operation"]
    Detect -->|"Install or update with skip-deps"| Check
    Detect -->|"macOS install or update"| MacDeps["Use native Homebrew formulae and pinned Oh My Zsh"]
    Detect -->|"Ubuntu or Debian install or update"| AptDeps["Use APT, pinned checkouts and Fastfetch fallback"]
    MacDeps --> Check{"Check what the new shell finds: does Zsh start?"}
    AptDeps --> Check
    Check -->|"Yes; optional parts that will not work are named"| Config["Apply the planned shell configuration"]
    Check -->|"No"| Unchanged["Stop; the shell configuration is not changed"]
```

The diagram follows operations that reach the installer. Canceling the bootstrap or requesting an update to the already installed release can end the run before Python setup. The shell dependency steps shown here run after installer planning and any required initial backup. Archive verification precedes the bootstrap dependencies, and nothing from the archive runs before it. Touch ID for sudo runs the archive's `touch_id.sh` with the password the Homebrew or Command Line Tools step asked for, before anything else from the internet runs; without such a step, `install.py` asks for it at its end. Download, trust-check or prerequisite failures stop the corresponding path before the next stage. See [Transactions and recovery](transactions-and-recovery.md) for what a failed run can leave behind.

| Boundary | Implementation |
| --- | --- |
| Native macOS | The bootstrap uses `/opt/homebrew/bin/brew`. If it is missing, `ensure_homebrew` asks for consent and checks Apple notarization and Homebrew's Developer ID before invoking the privileged package installer. Optional Command Line Tools use Apple's update service or installer UI. Homebrew supplies Python if a suitable interpreter is unavailable. A local install expects Homebrew to be present when installing dependencies. |
| Ubuntu, Debian and WSL | The bootstrap offers APT installation if Python is missing. `install_apt_dependencies` queries installed packages and uses APT for missing packages, including Zsh, with root or `sudo` as needed. Its package install uses a command-scoped noninteractive setting. |
| Sources outside the package manager | The pins and checksums come from `dependencies.json` ([Dependency manifest](dependencies.md)). Both platforms use a pinned Oh My Zsh checkout. Linux also uses pinned Powerlevel10k and, when needed, legacy fzf integration. An existing checkout at a commit SSC shipped earlier is replaced inside the configuration transaction; one at another commit, or one that was changed, is refused ([Replacing a pinned checkout](transactions-and-recovery.md#replacing-a-pinned-checkout)). Linux uses Fastfetch from APT when available, with the pinned official `.deb` for the CPU (amd64 or aarch64) and SHA-256 verification as the fallback when Fastfetch is missing and unavailable in APT. |
| PowerShell 7 (macOS and Linux) | Opt-in with `--powershell`, remembered in `powershell.json`; `get.sh` asks once on a first installation where a native `pwsh` is on PATH (never Windows' `pwsh.exe` through WSL). SSC never installs PowerShell. `profile.ps1` and `ssc.omp.json` go to the SSC data directory's `powershell` folder, recorded with their SHA-256: a file that changed since, or one that was there before SSC, stays the user's. The block goes into `$PROFILE.CurrentUserAllHosts` (`${XDG_CONFIG_HOME:-~/.config}/powershell/profile.ps1`), placed by `get.ps1`'s own functions so every system puts it after `using` and `param` alike; a linked profile, one outside the home directory or one `pwsh` reports at another path is left with the lines to add by hand. When `pwsh` reads another profile than the recorded one (`XDG_CONFIG_HOME` changed, say), SSC's block leaves the old one first, in the same transaction; an edited block keeps the old profile recorded and the new one is not set up. Oh My Posh comes from Homebrew on macOS; Ubuntu and Debian have no package, so the prompt falls back to PowerShell's own. |

After the dependency step, and also with `--skip-deps`, `dependencies.check` runs fixed read-only commands to see what the new shell will find ([Capability checks](dependencies.md#capability-checks)). The default path installs required tools that are missing and upgrades nothing (`HOMEBREW_NO_INSTALL_UPGRADE` on macOS). `--with-tools` expands the dependency set and allows selected upgrades on macOS. `--skip-deps` uses an environment provisioned separately. Restore and recovery skip shell dependency installation.

## Windows installer (issues #6 and #38)

`get.ps1` configures the environments the user picks: PowerShell 7 on Windows itself (issue #38), and Zsh in WSL2 Ubuntu or Debian, where it hands over to the same `get.sh`, which stays the only code that configures Zsh. It runs in Windows PowerShell 5.1 and PowerShell 7 through `irm | iex`, never elevates itself, changes no execution policy and asks before every change to Windows. Its WSL, resume, font and Terminal helpers are adapted from Microsoft's WSL Comfort setup (see [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)). Only the `v0.0.0` test build renders it until it is tested on real Windows.

```mermaid
flowchart TD
    Start["irm get.ps1 | iex (or -Resume from RunOnce)"] --> Clear["Clear a pending continuation (not in a dry run)"]
    Clear --> Arch{"Native 64-bit Windows, x64 or ARM64?"}
    Arch -->|"No (x86, other)"| Stop["Stop, nothing changed"]
    Arch -->|"Yes"| Targets["List from wsl --list and the registry, starting no distribution: PowerShell 7 (Windows), Zsh per WSL2 distribution (or WSL to install)"]
    Targets -->|"One entry, -PowerShell or -Distribution"| Chosen["Chosen environments"]
    Targets -->|"Several"| Menu["Numbered list: 1,2 / 1 2 / 12 / A; X cancels; invalid answers ask again"]
    Menu --> Chosen
    Chosen --> Pwsh["PowerShell 7: plan of native tools"]
    Pwsh --> WinGet{"Tools missing?"}
    WinGet -->|"Yes"| Get["WinGet working, or register App Installer after a yes"]
    Get --> Install["One yes, then winget install --id ID --exact --architecture x64/arm64, silent"]
    Install --> Verify["Refresh PATH; check each program's CPU (PE header, MSIX package)"]
    WinGet -->|"No"| Profile
    Verify --> Profile["SSC's profile to %LOCALAPPDATA%; marked block at the top of $PROFILE.CurrentUserAllHosts"]
    Chosen --> Wsl["Zsh: install or open the distribution, check it is Ubuntu or Debian, curl, pinned get.sh in this console"]
    Profile --> Extras["Ask: MesloLGS NF fonts; a Windows Terminal fragment per environment"]
    Wsl -->|"get.sh installed or updated, SSC state present"| Extras
    Wsl -->|"get.sh canceled, restored or failed"| Skip["Say how it ended; no Windows parts for it"]
    Extras --> Record["Record each font, fragment and the profile block before adding it; never replace a font or fragment that is already there"]
    Chosen --> Platform["WSL missing: ask, wsl --install --no-distribution, continuation, restart (last)"]
    Platform -.->|"Next sign-in: pinned get.ps1 -Resume"| Start
```

| Boundary | Implementation |
| --- | --- |
| Architecture | The native CPU comes from the registry, also when PowerShell runs emulated. x64 and ARM64 are supported; WinGet gets `--architecture x64` or `arm64`. After installing, SSC reads each program's PE header (or, for MSIX packages, the package's architecture) and reports any build that is not native. A tool already present as an emulated build is reported and kept, not installed twice. eza has no ARM64 build yet: on Windows on ARM it is left out and the profile lists files with `Get-ChildItem`. |
| WinGet | Used only for the PowerShell 7 target. A working `winget --version` is enough; if it is missing, SSC offers Microsoft's registration of App Installer for the current user (no download, no administrator rights) and otherwise points to Microsoft's instructions. Packages are exact IDs from the `winget` source: Microsoft.PowerShell and JanDeDobbeleer.OhMyPosh (MSIX, per user), Git.Git (`--scope user`), Fastfetch-cli.Fastfetch, ajeetdsouza.zoxide, junegunn.fzf (`--installer-type portable`) and eza-community.eza. One question lists them and says that installing accepts their licenses and the source agreement; then they install with `--silent --disable-interactivity`. Only missing tools are installed, and with `--no-upgrade`, so WinGet never upgrades a package that is already installed (its command not on PATH, say): it reports it as installed. A failed package is reported and the others continue. `-WithTools` adds optional packages to the same list: jqlang.jq, BurntSushi.ripgrep.MSVC, sharkdp.fd, sharkdp.bat and JesseDuffield.lazygit, all portable with native x64 and ARM64 builds (#67). What goes wrong with one of them is a note, not a failure of the target, and with only these missing, a no or a missing WinGet leaves them out and the profile is still set up. Python stays out on Windows: nothing in SSC's Windows target needs it, and the Store's `python.exe` alias in WindowsApps would hide whether a real interpreter works. |
| PATH | After installing, the session's PATH gets the new entries of the saved machine and user PATH, after its own entries, which keep their order. SSC writes no PATH itself; installers and WinGet do. |
| WSL discovery | The list comes from `wsl --list --verbose` and WSL's registry (default user, and the system where the registry says it: a `Flavor` value or the Store package). No distribution is started before the user chooses it. One whose system the registry does not say, such as an imported one, is listed as "system checked when chosen". After the choice, SSC reads its `/etc/os-release` and checks for curl. A system other than Ubuntu or Debian stops that environment as `unsupported`, and nothing is changed in it. WSL1, other systems the registry names, and distributions whose default user is root are listed as skipped. |
| PowerShell profile | `profile.ps1` and `ssc.omp.json` from the verified archive go to `%LOCALAPPDATA%\Sexy Shell Config\powershell`. PowerShell 7 reports its own `$PROFILE.CurrentUserAllHosts`; SSC backs that file up and adds one marked block at its top (after `using` statements and a `param` block), keeping its encoding, so the settings already in it run after SSC's and win. With code on the same line after the `param` block, the block starts right after it, so that code still follows. The edited profile must parse, or it is left as it was. A profile that does not parse, is not UTF-8 or UTF-16, or is a symbolic link is not changed. Each write goes to a temporary file that then replaces the profile, and only while the profile still has the content SSC read, so an edit made meanwhile is never overwritten and an interruption never leaves a partial file. `windows.json` records the profile and the SHA-256 of each file SSC wrote: SSC replaces or removes its two files only while they still match, and `-Restore` removes the block only while it is exactly as SSC wrote it. Anything changed is left and named; what could not be removed stays in the record for the next `-Restore`. When PowerShell reports another profile than the recorded one (Documents moved to OneDrive, say), SSC first takes its block out of the old profile under the same rule; if that block was edited, the new profile is not set up and the old one stays recorded. An execution policy that blocks profiles is reported, not changed. A profile for the current host only (`Microsoft.PowerShell_profile.ps1`) loads after this one, so it wins as well. |
| Elevation | Only `wsl --install --no-distribution` needs administrator rights, and `wsl.exe` asks Windows for them itself. Every WinGet package SSC lists installs for the current user (MSIX, a portable zip, or Git with `--scope user`, checked in their manifests on 2026-12-06); should a later version need administrator rights, Windows asks. Everything else is per user: HKCU RunOnce, `%LOCALAPPDATA%\Microsoft\Windows\Fonts` with HKCU font registration, a Windows Terminal fragment in `%LOCALAPPDATA%`, and SSC's folder. |
| Resume after restart | The RunOnce value is a readable command that downloads the same versioned `get.ps1` again and runs it as a script block, like the command the user ran; no `-ExecutionPolicy`, no encoded command. It is set only after a yes, and offered only when it fits RunOnce's 260 characters. The chosen distribution is not part of it: it waits in `%LOCALAPPDATA%\Sexy Shell Config\resume-distribution`, which `-Resume` reads (names checked like `-Distribution`). Both are cleared at every start and by `-Restore`. A resumed run continues only with WSL. |
| Handoff | `Invoke-NativeConsole` starts `wsl.exe` in the same console, so `get.sh` reads `/dev/tty`, Ctrl+C reaches it and its exit code comes back. `get.sh` writes how it ended (install, update, restore or canceled) to the file `SSC_RESULT` names, and the Linux command turns that into its exit code, so a cancel on an installed distribution is not taken for a finished installation. The command contains no quotes, so the dry-run line can be pasted as it is; `set -f` and an empty `IFS` keep each temporary path one word, also with spaces in `TMPDIR`, and a trap removes the temporary files on every exit. |
| Failure | Each environment is installed on its own; a failure is reported, the next one still runs, and a summary lists each one. A failed WSL step names what this run already changed (a distribution, the Linux user, curl). The exit code is not 0 when any environment did not finish. |
| Undo | `get.ps1 -Restore` removes only what `%LOCALAPPDATA%\Sexy Shell Config\windows.json` lists (fonts, font registry values, fragments, SSC's profile block) and SSC's profile files, and cancels a pending RunOnce value. Each entry is saved before its change; a font or fragment holds the SHA-256 of what SSC wrote and is removed only while it is in SSC's own folder and still what SSC wrote, so a later edit stays. What could not be removed stays in the record and the exit code is 1; a record that cannot be read changes nothing. The WinGet packages stay; it lists `winget uninstall` commands for them. WSL and distributions stay; inside Linux, `ssc restore` undoes SSC. See [restore boundaries](transactions-and-recovery.md#what-restore-leaves-alone). |

See [get.sh](../../get.sh), [get.ps1](../../get.ps1), [Windows tests](../../tests/windows/), [install.sh](../../install.sh), [install.py](../../install.py), [bootstrap tests](../../tests/test_get.py) and [installer tests](../../tests/test_install.py).
