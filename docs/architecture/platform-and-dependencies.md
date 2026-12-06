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
    Detect -->|"Install or update with skip-deps"| Config
    Detect -->|"macOS install or update"| MacDeps["Use native Homebrew formulae and pinned Oh My Zsh"]
    Detect -->|"Ubuntu or Debian install or update"| AptDeps["Use APT, pinned checkouts and Fastfetch fallback"]
    MacDeps --> Config["Apply the planned shell configuration"]
    AptDeps --> Config
```

The diagram follows operations that reach the installer. Canceling the bootstrap or requesting an update to the already installed release can end the run before Python setup. The shell dependency steps shown here run after installer planning and any required initial backup. Archive verification precedes the bootstrap dependencies, and nothing from the archive runs before it. Touch ID for sudo runs the archive's `touch_id.sh` with the password the Homebrew or Command Line Tools step asked for, before anything else from the internet runs; without such a step, `install.py` asks for it at its end. Download, trust-check or prerequisite failures stop the corresponding path before the next stage. See [Transactions and recovery](transactions-and-recovery.md) for what a failed run can leave behind.

| Boundary | Implementation |
| --- | --- |
| Native macOS | The bootstrap uses `/opt/homebrew/bin/brew`. If it is missing, `ensure_homebrew` asks for consent and checks Apple notarization and Homebrew's Developer ID before invoking the privileged package installer. Optional Command Line Tools use Apple's update service or installer UI. Homebrew supplies Python if a suitable interpreter is unavailable. A local install expects Homebrew to be present when installing dependencies. |
| Ubuntu, Debian and WSL | The bootstrap offers APT installation if Python is missing. `install_apt_dependencies` queries installed packages and uses APT for missing packages, including Zsh, with root or `sudo` as needed. Its package install uses a command-scoped noninteractive setting. |
| Sources outside the package manager | Both platforms use a pinned Oh My Zsh checkout. Linux also uses pinned Powerlevel10k and, when needed, legacy fzf integration. `install_checkout` rejects an existing checkout at a different revision. Linux uses Fastfetch from APT when available, with the pinned official `.deb` for the CPU (amd64 or aarch64) and SHA-256 verification as the fallback when Fastfetch is missing and unavailable in APT. |

The default path installs required tools. `--with-tools` expands the dependency set and allows selected upgrades on macOS. `--skip-deps` uses an environment provisioned separately. Restore and recovery skip shell dependency installation.

## Windows bootstrap (draft, issue #6)

`get.ps1` prepares Windows and hands over to the same `get.sh`, which stays the only code that configures Zsh. It runs in Windows PowerShell 5.1 and PowerShell 7 through `irm | iex`, never elevates itself, changes no execution policy and asks before every change to Windows. Its WSL, resume, font and Terminal helpers are adapted from Microsoft's WSL Comfort setup (see [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)). Only the `v0.0.0` test build renders it until it is tested on real Windows.

```mermaid
flowchart TD
    Start["irm get.ps1 | iex (or -Resume from RunOnce)"] --> Clear["Clear a pending continuation (not in a dry run)"]
    Clear --> Arch{"Native x64 Windows?"}
    Arch -->|"No (ARM64, x86)"| Stop["Stop, nothing changed"]
    Arch -->|"Yes"| Ready{"WSL ready?"}
    Ready -->|"No"| Platform["Ask, then wsl --install --no-distribution (wsl.exe asks for admin)"]
    Platform -->|"Declined or refused"| Stop
    Platform --> Resume["Ask: continue once after sign-in (HKCU RunOnce)"]
    Resume --> Reboot["Ask to restart"]
    Reboot -.->|"Next sign-in: pinned get.ps1 -Resume"| Start
    Ready -->|"Yes"| Choose["Choose a WSL2 Ubuntu or Debian, or a new one"]
    Choose -->|"New"| Distro["Ask, then wsl --install --distribution NAME --no-launch"]
    Distro --> User["Open it once to create the Linux user"]
    Choose -->|"Never opened"| User
    Choose -->|"Set up"| Curl{"curl present?"}
    User --> Curl
    Curl -->|"No"| Apt["Ask, then apt-get install curl as root in the distribution"]
    Curl -->|"Yes"| Handoff["Download pinned get.sh, check SHA-256, run it in this console"]
    Apt --> Handoff
    Handoff -->|"get.sh failed"| Failed["Report the code and what this run changed (distribution, user, curl); no fonts or profile"]
    Handoff -->|"get.sh: canceled, restored or no result"| End["Say how it ended; no Windows parts"]
    Handoff -->|"get.sh: installed or updated"| Installed{"SSC state present in Linux?"}
    Installed -->|"No"| End
    Installed -->|"Yes"| Extras["Ask: MesloLGS NF fonts from the pinned archive; Windows Terminal fragment"]
    Extras --> Record["Record each font and fragment, with its SHA-256, before adding it; never replace one that is already there"
```

| Boundary | Implementation |
| --- | --- |
| Elevation | Only `wsl --install --no-distribution` needs administrator rights, and `wsl.exe` asks Windows for them itself. Everything else is per user: HKCU RunOnce, `%LOCALAPPDATA%\Microsoft\Windows\Fonts` with HKCU font registration, and a Windows Terminal fragment in `%LOCALAPPDATA%`. |
| Resume after restart | The RunOnce value is a readable command that downloads the same versioned `get.ps1` again and runs it as a script block, like the command the user ran; no `-ExecutionPolicy`, no encoded command. It is set only after a yes, cleared at every start and by `-Restore`. |
| Handoff | `Invoke-NativeConsole` starts `wsl.exe` in the same console, so `get.sh` reads `/dev/tty`, Ctrl+C reaches it and its exit code comes back. `get.sh` writes how it ended (install, update, restore or canceled) to the file `SSC_RESULT` names, and the Linux command turns that into its exit code, so a cancel on an installed distribution is not taken for a finished installation. The command contains no quotes, so the dry-run line can be pasted as it is; `set -f` and an empty `IFS` keep each temporary path one word, also with spaces in `TMPDIR`, and a trap removes the temporary files on every exit. |
| Failure | A failed step names what this run already changed (a WSL distribution, the Linux user, curl) and that SSC added no fonts or Terminal profile; these stay, and running SSC again continues. `get.sh` reports its own changes. |
| Undo | `get.ps1 -Restore` removes only the fonts, font registry values and fragments listed in `%LOCALAPPDATA%\Sexy Shell Config\windows.json`, and a pending RunOnce value. Each entry is saved before its change and holds the SHA-256 of what SSC wrote: a file or value is removed only while it is in SSC's own folder and still what SSC wrote, so a later edit stays. What could not be removed stays in the record and the exit code is 1; a record that cannot be read changes nothing. WSL and distributions stay; inside Linux, `ssc restore` undoes SSC. See [restore boundaries](transactions-and-recovery.md#what-restore-leaves-alone). |
| Windows on ARM | Refused before any change (support is a later step of issue #6). |

See [get.sh](../../get.sh), [get.ps1](../../get.ps1), [Windows tests](../../tests/windows/), [install.sh](../../install.sh), [install.py](../../install.py), [bootstrap tests](../../tests/test_get.py) and [installer tests](../../tests/test_install.py).
