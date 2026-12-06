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

See [get.sh](../../get.sh), [install.sh](../../install.sh), [install.py](../../install.py), [bootstrap tests](../../tests/test_get.py) and [installer tests](../../tests/test_install.py).
