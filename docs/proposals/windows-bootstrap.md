# Proposal: Windows bootstrap for WSL2 (issue #6)

Status: **research and technical design, not implemented.** Nothing here is
part of v1.1.0. Written in December 2026, after v1.1.0 was prepared.

This proposal follows [DESIGN_PRINCIPLES.md](../../DESIGN_PRINCIPLES.md):
reuse what works (the Linux installer inside WSL and Microsoft's own WSL
installer), ask only when it matters, change nothing silently, and keep every
Windows-side change reversible on its own.

## 1. Goal and non-goals

**Goal.** On a fresh Windows 10/11 x86-64 computer, one PowerShell command
should leave the user with WSL2, a supported distribution (Ubuntu by default,
Debian as an option), SSC installed inside it for the normal Linux user, and,
if the user wants it, Windows Terminal set up with the right font.

**Non-goals for the first version:**
- Windows on ARM. It is detected and reported as not supported yet; see section 9.
- Changing firmware. Enabling VT-x or AMD-V stays a guided, manual step.
- Converting WSL1 distributions, or deleting, unregistering or resetting any
  distribution.
- Installing anything on Windows other than WSL and its distribution, which
  Microsoft installs, and, as an option, the four MesloLGS NF fonts for the
  current user.
- Telemetry, a background service, or anything that stays running.

## 2. What already works and is reused

| Part | Reused as is |
| --- | --- |
| Linux side | `get.sh` runs unchanged inside the distribution. It already handles APT, Python, Zsh (#17), consent, `sudo`, backups and `ssc-restore`. |
| Integrity | The release workflow already pins the archive's SHA-256 in `get.sh`. `get.ps1` is rendered the same way, with the SHA-256 of `get.sh` and of the archive pinned in it. |
| Fonts | The release archive already contains `fonts/meslo/*.ttf`, and `terminal_setup.py` names the four files. |
| Restore | Linux-side restore is `ssc-restore`. The Windows side gets its own small restore that only reverses its own changes (section 7). |

**Microsoft's tools do the Windows work.** `wsl.exe --install` enables the
required Windows features and installs WSL and the distribution. SSC does not
call DISM itself, except to tell the user about it when `wsl.exe` cannot run.

## 3. Facts from Microsoft's documentation

Read from the sources of learn.microsoft.com: the MicrosoftDocs/wsl repository
at commit `526e577` (6 Nov 2026) and MicrosoftDocs/terminal at commit
`886e4d1` (30 Nov 2026).

- **Requirements.** Windows 10 version 2004 (build 19041) or later, or Windows 11.
  `wsl --install` runs in an elevated PowerShell and is followed by a restart
  (`WSL/install.md`).
- **`wsl --install` options** (`WSL/basic-commands.md`):
  - `--distribution` / `-d`, `--no-launch`, `--web-download`, `--location`;
  - only when WSL is not installed yet: `--inbox`, `--enable-wsl1`,
    `--no-distribution`;
  - `--name <name>` registers a distribution under another name
    (`WSL/build-custom-distro.md`, `oobe.defaultName`).
- **Behaviour.** `wsl --install` alone works only when WSL is not installed;
  otherwise it prints help. If the download hangs, the documented fallback is
  `--web-download` (`WSL/install.md`).
- **Inspecting and running.**
  - `wsl --list --online` lists the installable distributions;
    `wsl --list --verbose` shows each one's WSL version.
  - `wsl --set-version <distro> 2` converts a distribution. SSC never runs
    this by itself.
  - `wsl --status`, `wsl --version`, `wsl --update [--web-download]`.
  - `wsl --distribution <name> --user <user>` runs a distribution as a given
    user.
- **First launch.** The first launch of a new distribution creates the Linux
  user interactively. Modern tar-based distributions do it with an OOBE
  command from `/etc/wsl-distribution.conf` (`[oobe] command`,
  `defaultUid = 1000`). If that command fails, no shell opens
  (`WSL/build-custom-distro.md`).
- **Virtualization errors.** `0x80370102` ("Please enable the Virtual Machine
  Platform Windows feature and ensure virtualization is enabled in the BIOS")
  and `0x80070003` (`WSL/troubleshooting.md`).
  - The documented steps: enable virtualization in the firmware; WSL2 needs
    SLAT; enable the Virtual Machine Platform feature; on a VM, nested
    virtualization; `bcdedit /enum | findstr -i hypervisorlaunchtype` must not
    be `Off`.
  - Full Hyper-V is not needed: WSL2 uses the "Virtual Machine Platform"
    component (`WSL/faq.yml`).
- **Manual path.** `dism.exe /online /enable-feature
  /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart` and the same
  for `VirtualMachinePlatform` (`WSL/install-manual.md`).
- **Windows Terminal fragments** (`TerminalDocs/json-fragment-extensions.md`):
  - A per-user fragment goes to
    `%LOCALAPPDATA%\Microsoft\Windows Terminal\Fragments\{app-name}\{file}.json`,
    and every `.json` file in that folder is read.
  - A fragment can add profiles or change an existing one through
    `"updates": "{GUID}"`. The GUID of a WSL profile that Terminal generated
    is UUIDv5 of the distribution's name (UTF-16LE) in the namespace
    `{2bde4a90-d05f-401c-9492-e40884ead1d8}`.
  - Fragments must be written as UTF-8 (`Out-File -Encoding utf8`), not
    PowerShell's default UTF-16LE.
  - Fragments cannot set global settings such as `defaultProfile`.

**Not confirmed from Microsoft's documentation in this research,** to check
on real Windows:
- whether `wsl.exe` output is UTF-16LE and whether the `WSL_UTF8=1` variable
  changes it (the plan avoids parsing that output);
- the per-user font installation folder and registry key;
- how `Win32_Processor.VirtualizationFirmwareEnabled` behaves when a
  hypervisor is already running.

## 4. Recommended flow

```
get.ps1 (Windows PowerShell 5.1 or PowerShell 7, normal user)
 1. Check: Windows build >= 19041, 64-bit, x86-64 host (ARM64: stop, see section 9)
 2. Read the state of WSL and the distributions (registry, read-only)
 3. Plan and show it: what is missing, what will be installed, which
    distributions get SSC, whether a restart or administrator rights are needed
 4. Ask once: "Continue? [Y/n]" (more only for real choices: distributions, Terminal)
 5. If WSL is missing: elevate only this step (UAC), run
      wsl.exe --install --no-distribution
    then register the resume step (section 6) and ask to restart
 6. After the restart, or straight away if WSL was present:
    if virtualization is not available, explain the firmware step and stop
    (resume stays registered, with the user's consent)
 7. For a new distribution: wsl.exe --install -d Ubuntu --no-launch
    (or Debian), then open it once in a window for the user's own account
    and password (Microsoft's first-launch step; SSC never handles passwords)
 8. For each chosen WSL2 distribution with a non-root default user:
    copy the verified get.sh to a temporary Windows file, run
      wsl.exe -d <name> -- bash <path of get.sh in /mnt/...>
    interactively, so get.sh asks its own questions
 9. Optional: fonts and Windows Terminal (section 7)
10. Remove the resume step and the state file, and say what was done
```

## 5. Detection without fragile parsing

- **Architecture.** `[System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture`,
  which reports the host even when PowerShell runs as an x64 process under
  emulation. `PROCESSOR_ARCHITEW6432` is the fallback. ARM64 is reported as
  not supported yet.
- **WSL presence and distributions.** Read
  `HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss\{GUID}` (values
  `DistributionName`, `Version` 1 or 2, `DefaultUid`, `State`) and
  `DefaultDistribution`. This is read-only and avoids parsing the UTF-16
  output of `wsl.exe`. It must be confirmed on current WSL builds, with
  `wsl.exe --list --verbose` as the fallback.
- **Supported distributions.** Only Ubuntu and Debian, and only WSL2.
  - Others are listed as "left alone".
  - WSL1 is listed with the documented conversion command
    (`wsl --set-version <name> 2`) for the user to run if they want; SSC
    never converts.
  - The distribution's identity comes from `/etc/os-release` (`ID`), read
    with `wsl.exe -d <name> -- cat /etc/os-release`. The name alone is not
    trusted.
- **Default user.** `DefaultUid` is 0 means the distribution was never
  initialised, or runs as root. SSC then asks the user to finish the first
  launch, and never installs as root for them.
- **Virtualization.** These are hints for the message, not decisions:
  - `Win32_ComputerSystem.HypervisorPresent` true: virtualization works;
  - otherwise `Win32_Processor.VirtualizationFirmwareEnabled` and SLAT.

  The decision comes from the real result. When `wsl.exe` fails with
  `0x80370102` or `0x80070003`, SSC shows the documented steps. Firmware is
  never touched.

## 6. Restarts and resume

- **State.** `%LOCALAPPDATA%\SSC\bootstrap\state.json`: the version, the
  chosen distributions, the steps done and the Terminal choice. No secrets.
  It is written atomically: a temporary file, then a move.
- **Resume, only with consent.** One value under
  `HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce` runs the kept,
  verified copy of `get.ps1` with `-Resume` at the user's next logon.
  - `RunOnce` deletes the value before running it, so a failing resume can
    never loop.
  - No scheduled task, no service, and no administrator rights at logon.
  - The resume rechecks every prerequisite before it continues.
- **Every step is idempotent.** It checks first and does only what is missing:
  - WSL already present: no install;
  - distribution already registered: no install;
  - SSC already installed: `get.sh` runs its normal update path;
  - fragment already written: compared, and replaced only if different.
- **Cancel.** `get.ps1 -Cancel`, or answering N at the resume prompt, removes
  the `RunOnce` value and the state file. It never undoes WSL or a
  distribution.

## 7. Windows Terminal and fonts, opt-in and independently reversible

- **Fonts.** Ask "Install the MesloLGS NF fonts for your account? [Y/n]".
  - Copy the four files from the verified release archive into the per-user
    fonts folder and register them for the current user. No administrator
    rights are needed. The folder and key are to be confirmed (section 3).
  - Record the paths and SHA-256 in the state, as `inventory.json` does on
    Linux.
- **Profile font.** One fragment,
  `%LOCALAPPDATA%\Microsoft\Windows Terminal\Fragments\SexyShellConfig\ssc.json`,
  with `{"profiles": [{"updates": "{<GUID of the distribution's profile>}",
  "font": {"face": "MesloLGS NF"}}]}`.
  - Terminal applies it under the user's own settings, so anything the user
    set in `settings.json` still wins, and `settings.json` is not edited.
- **Default profile.** Optional and asked separately, because fragments
  cannot set it. This is the only change to `settings.json`:
  - first save a timestamped backup next to it;
  - change only `defaultProfile`;
  - record the old value.
- **Windows-side restore.** `get.ps1 -RestoreTerminal`:
  - deletes the fragment folder;
  - puts `defaultProfile` back only if it still has the value SSC set;
  - removes the fonts only if each file still has SSC's checksum.

  It never touches WSL, distributions, Linux files or `ssc-restore`.

## 8. Download and integrity: the command

- **The command.** Documented like the existing one, versioned through
  `releases/latest/download/get.ps1`:

  ```powershell
  irm https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.ps1 | iex
  ```

  This is the established pattern of PowerShell installers. Executing a
  downloaded string is not affected by the execution policy, so SSC does not
  pass `-ExecutionPolicy Bypass` or change the policy. The whole script must
  parse in Windows PowerShell 5.1.
- **Integrity.** `get.ps1` is rendered by the release workflow, like `get.sh`.
  - It pins the SHA-256 of `get.sh` and of the archive, and checks them with
    `Get-FileHash` before anything runs.
  - Downloads use HTTPS only. Windows PowerShell 5.1 needs TLS 1.2 enabled
    for the session
    (`[Net.ServicePointManager]::SecurityProtocol` with `Tls12`), and nothing
    else is relaxed.
  - Authenticode signing of `get.ps1` would be stronger, but needs a code
    signing certificate. It is left as a later decision.
- **Prompts and exit codes.** `get.sh` runs through `wsl.exe` attached to the
  same console, so its questions, Ctrl+C and exit code reach the user
  unchanged. `get.ps1` exits with `get.sh`'s status.

## 9. Windows on ARM (follow-up)

Detection is in place from the start: an ARM64 host stops with a clear
message. The later milestone needs:
- the Linux installer and its packages (eza, Fastfetch's `.deb` and the
  others) verified on `arm64` Ubuntu and Debian;
- `get.ps1` choosing the native path.

Windows' x64 emulation does not run x86-64 Linux binaries inside an ARM64
WSL2 distribution.

## 10. Prior art and licenses

| Project | What is learned | License |
| --- | --- | --- |
| Scoop installer (`irm get.scoop.sh \| iex`) | The one-line PowerShell pattern; per-user install without administrator rights. | Unlicense / MIT |
| Chocolatey `install.ps1` | TLS 1.2 handling in Windows PowerShell 5.1; clear errors. | Apache-2.0 |
| oh-my-posh (`oh-my-posh font install`) | Installing Nerd Fonts for the current user on Windows without administrator rights. | MIT |
| Microsoft WSL (open source since 2025) | Real error paths and options of `wsl.exe`. | MIT |

Only patterns are taken, no code. If code is ever adapted, its license notice
goes into `THIRD_PARTY_NOTICES.md`, as for #10. The project details above
come from general knowledge and must be checked before any code is adapted.

## 11. Test plan before any release

Real Windows 11 and Windows 10 22H2 on x86-64, including a VM with nested
virtualization off:

1. Fresh install, no WSL: Ubuntu by default, then Debian.
2. WSL present with one, then several distributions: select one, several,
   all supported ones. Unsupported and WSL1 distributions stay untouched.
3. Virtualization off: clear guidance, the resume works after it is enabled.
4. Restart, a cancelled UAC prompt, Ctrl+C at every step, and a run twice in
   a row: no duplicate changes.
5. Terminal: fragment only; with the default profile; `-RestoreTerminal`
   leaves Linux and WSL as they were; user changes in `settings.json` survive.
6. macOS and Linux installation unchanged (CI as today).

Automated: PowerShell syntax and PSScriptAnalyzer in CI on `windows-latest`.
Unit tests (Pester) for the planning logic, with `wsl.exe`, the registry and
UAC mocked. GitHub's Windows runners cannot run WSL2 reliably, so the real
flow stays a manual test.

## 12. Open decisions for the maintainer

1. Whether to offer `get.ps1` only, or also a signed `.ps1` download for
   environments with `AllSigned`.
2. Whether the optional fonts may be installed without Windows Terminal being
   present.
3. Whether to set the default Terminal profile at all, or leave it to a
   documented manual step (simpler, and no `settings.json` edit).
