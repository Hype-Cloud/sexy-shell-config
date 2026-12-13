# Installation, backups and recovery

[← Back to the README](../README.md)

## What a computer needs

| System | Notes |
| --- | --- |
| **macOS on Apple Silicon** (M1 or later) | Primary platform. An administrator account, if Homebrew or the optional Command Line Tools are installed. |
| **Ubuntu or Debian** (64-bit, x86-64 or ARM64) | Uses the distribution's APT packages. `sudo` is used for APT when packages are missing. ARM64 is covered by automated tests only. |
| **Windows with WSL2** (Ubuntu or Debian, x86-64 or ARM64) | As above, inside WSL, or let the [Windows installer](#windows) set up WSL2 and hand over to it. For icons, set the font in Windows Terminal ([how](USAGE.md#fonts-and-terminals)). |
| **Windows, PowerShell 7** (x86-64 or ARM64) | The [Windows installer](#windows) installs the tools with WinGet as native builds for your account. ARM64 and the Windows installer are covered by automated tests on hosted runners. |

Intel Macs and 32-bit systems are not supported. The one-line installer needs
`bash` and `curl`. macOS includes `curl`; if Ubuntu or Debian (also in
WSL) does not have it, install it first with `sudo apt-get install curl`. Zsh does not need to be installed: SSC
installs it with APT and never changes your login shell. The one exception is a WSL
distribution that the [Windows installer](#windows) sets up from its first run: there Zsh
becomes the login shell of the new account you create in it, and only of that account.
Accounts that already existed are never changed.

SSC sets up Zsh's startup files in your home folder (`~/.zshrc` and
`~/.zprofile`). If Zsh reads them from another folder (`ZDOTDIR`, exported or
set in `~/.zshenv`), SSC would not load there, so the installer says so and
stops before it asks or changes anything. VS Code's terminal, which sets a
temporary `ZDOTDIR` of its own, is fine. Restore works either way.

*Zero prerequisites* means there are no tools to install by hand first. It
does not mean zero dependencies: SSC installs what it needs, and macOS may ask
for your administrator password.

## What the installer does

1. **Asks its questions first:** Nano as your default terminal editor, iTerm2
   (Mac, only if it is missing, default No), Apple's Command Line Tools (Mac,
   first installation, only if they are missing) and PowerShell 7 (first
   installation, only where `pwsh` is installed, see below). Then SSC
   downloads the release archive and checks its SHA-256; nothing from the
   archive runs before that check, and steps 2 to 4 come only after it. Touch
   ID for sudo (see below) and Homebrew (Mac, only if it is missing) are asked
   after the check. (v1.1.0 does steps 2 to 4 before the download.)
2. **Homebrew (Mac):** downloads Homebrew's official package and installs it
   only after macOS accepts it as notarized and Homebrew's Developer ID
   (927JGANW46) signed it. macOS may ask for your administrator password;
   nothing appears while you type it, and SSC does not store it. SSC adds
   Homebrew to your shell, so there are no PATH steps to follow. If Homebrew is
   already installed, no password is needed for Homebrew. Installing Apple's
   optional Command Line Tools may still require administrator permission.
3. **Apple Command Line Tools (optional, Mac):** compilers, `make` and Git,
   recommended if you write code or use AI coding assistants. SSC searches
   Apple's update service for up to two minutes and shows the progress. **S**
   or Ctrl+C skips the search; once Apple's installation runs, S only stops
   SSC's waiting. If Apple's service fails, SSC can open Apple's own
   installation window, which may appear behind your terminal. SSC never
   depends on them. Install them later with `xcode-select --install` or from
   [Apple Developer Downloads](https://developer.apple.com/download/all/).
   After this step SSC drops the administrator permission.
   **Touch ID for sudo (optional, Mac)** is turned on with the password one of
   these two steps asked for, before anything else from the internet runs, so
   it needs no password of its own. When neither step runs, SSC asks for the
   password once, at the end.
4. **Python:** if no Python 3.9+ works, SSC installs it with Homebrew on macOS
   or offers to install it with APT on Ubuntu and Debian.
5. **SSC itself,** from the archive checked in step 1: asks whether to keep your aliases (only if your
   `~/.zshrc` has some, see [Your aliases from before SSC](USAGE.md#your-aliases-from-before-ssc)),
   backs up your existing shell configuration, installs the shell tools, and
   writes the configuration.

SSC uses only the native Homebrew in `/opt/homebrew` and native Apple Silicon
builds of its shell tools. If your terminal runs under Rosetta, the installer
starts itself again natively. An Intel Homebrew in `/usr/local` is left alone
and not used. iTerm2 ships one Universal app.

SSC does not require changes to macOS security settings.

### Touch ID for sudo (Mac)

New in v1.2.0; v1.1.0 does not ask about it.

On a first installation at a terminal, SSC asks **Enable Touch ID for sudo?
[y/N]**, but only when Apple's LocalAuthentication says this Mac can use
Touch ID right now (built in or on a Magic Keyboard with Touch ID, with an
enrolled finger) and Touch ID is not on for sudo yet. The check shows no
dialog and needs no password. Linux, WSL, Macs without Touch ID, updates and
installations without a terminal are never asked.

- `--touch-id` turns it on without asking, `--no-touch-id` never asks. Without
  a terminal, only `--touch-id` turns it on. The choice is not remembered:
  updates do not ask again.
- If turning it on fails, or you cancel the password, SSC is still installed
  and says how to try again: `ssc touch-id on`.
- What it changes, and how to undo it: [Touch ID for sudo](USAGE.md#touch-id-for-sudo-macos).

### PowerShell 7 (macOS and Linux)

Zsh stays your shell. Where PowerShell 7 (`pwsh`) is already installed, a
first installation at a terminal asks **Set up PowerShell 7 as well? [y/N]**.
So does `ssc update` from an earlier release, once, before it downloads
anything, and the installer's **Install or update** over an existing
installation (as the Windows installer runs it in a WSL distribution you
chose; SSC starts no other distribution to look for PowerShell). With yes,
the update finishes first and PowerShell 7 is set up
after it, with its own backup, so a problem there leaves the update in place.
Without a terminal nothing is asked. SSC never installs PowerShell itself: see
Microsoft's
[installation instructions](https://learn.microsoft.com/powershell/scripting/install/installing-powershell).
On Ubuntu on ARM64, Microsoft's APT repository has no PowerShell package
(checked for 24.04 and 26.04); its release `.deb` or `.tar.gz` works there, and
you update it yourself.

- `--powershell` sets it up without asking, `--no-powershell` takes it out
  again. The choice is remembered, so updates keep it; type
  `ssc update --powershell` or `ssc update --no-powershell` to change it.
- SSC copies its PowerShell profile and prompt theme to
  `~/.local/share/ssc/powershell` and adds a marked block at the top of
  PowerShell's own profile (`~/.config/powershell/profile.ps1`), after any
  `using` lines, that loads them. Your lines after the block still win; your
  own settings go in `profile.local.ps1` next to SSC's profile.
- The change is part of SSC's backup and rollback like the Zsh files, and
  `ssc restore` takes the block out again (also without `pwsh`). SSC only
  changes what is still as it wrote it: an edited block, a changed SSC file or
  a profile that is a link stays, with a note saying what to do.
- The prompt comes from Oh My Posh. On a Mac SSC installs it with Homebrew
  (not with `--skip-deps`). Ubuntu and Debian have no package for it, so
  PowerShell keeps its own prompt there unless you
  [install it yourself](https://ohmyposh.dev/docs/installation/linux);
  everything else works without it.

### How dependencies are installed

- **macOS:** Homebrew formulae and casks.
- **Ubuntu and Debian:** the distribution's APT packages, with pinned upstream
  checkouts of Oh My Zsh and Powerlevel10k, and pinned fzf shell integration
  where the APT version is old. Ubuntu 24.04 LTS has no Fastfetch package, so
  SSC installs the official Fastfetch 2.71.0 `.deb`, verified by a pinned
  SHA-256 checksum, without adding a package repository. APT installs run
  without setup questions (`DEBIAN_FRONTEND=noninteractive` for that command
  only).

## Windows

`get.ps1` asks first which setup you want, before it looks at WSL:

| Choice | What it does |
| --- | --- |
| 1) Zsh + PowerShell (recommended, Enter) | PowerShell 7 on Windows first, then Zsh in WSL2. PowerShell stays set up whatever happens with WSL (a download, a restart, a decline). |
| 2) PowerShell only | PowerShell 7 on Windows. WSL is not used or changed. |
| 3) Zsh only | Zsh in WSL2. Your PowerShell profile is not changed. |

For Zsh it then shows the WSL targets in two groups (#93): existing
distributions to configure (they keep their files and applications), and a
fresh Ubuntu or Debian installation. A fresh installation of a distribution
you have already is a separate WSL instance under a name of its own (SSC
suggests one, such as `Debian-2`, and checks yours before anything changes);
it needs `wsl --install --name`, WSL 2.4.4 or later. `A`, listed in the
existing group, takes every existing distribution, never a fresh one; it can
be mixed with numbers, such as `A,3` for all existing ones and the fresh
installation numbered 3 (any case, commas, semicolons or spaces; duplicates
count once). An answer with a number outside the list or an unknown entry is
refused as a whole, and nothing is chosen. Choosing a fresh installation by
its number is the consent to install it, so SSC does not ask again.

Then it asks once how to configure (#115):

| Choice | What it does |
| --- | --- |
| 1) Recommended setup (Enter) | Routine questions take their default, each said in one line. |
| 2) Custom setup | Every question is asked. |

Questions and how Recommended answers them:

| Question | Kind | Recommended |
| --- | --- | --- |
| Setup (Zsh + PowerShell, PowerShell, Zsh), WSL targets, fresh instance name | Scope | Asked |
| Install WinGet packages, accept their licenses | Consent | Asked |
| Install WSL, restart, restart into UEFI | Consent, safety | Asked |
| Continue SSC once after the restart (a window when you sign in; closing it skips it) | Routine | Yes, said in the Install WSL question |
| Make an SSC profile the Windows Terminal default | Consent | Asked (No by default); not asked again when new tabs open one of SSC's Zsh profiles for the chosen environments already (said in one line) |
| Register App Installer, install curl in WSL, MesloLGS NF fonts, Terminal profile per environment | Routine | Yes |
| `get.sh` in WSL: Install or update menu, Nano as editor, Python with APT | Routine | Install; Nano unless your account has an editor of its own (`VISUAL`, `EDITOR`, Git's `core.editor`) or an earlier SSC answer, which stay; Yes |
| `get.sh` in WSL: set up PowerShell 7 in Linux | Routine | No |
| `install.py`: import your aliases | Routine | Yes (yours win) |
| Restore, removing a distribution, discarding pending work | Consent, safety | Asked |

SSC's own questions per path, counted from the code (native Windows, WSL
account setup, UAC and `sudo` prompts not counted; a question only where
its step applies; not yet counted on hardware):

| Path | Recommended | Custom (every routine question, as before #115) |
| --- | --- | --- |
| PowerShell only | 2-3: setup, mode, WinGet packages if any are missing | up to 6: also App Installer, fonts, the PowerShell 7 profile |
| Zsh + PowerShell, one existing distribution | 3-5: setup, WSL targets, mode, WinGet packages, default profile (not when an SSC Zsh profile is the default already) | up to ~14: also App Installer, fonts, a profile per environment, curl, the continuation, and in Linux the menu, Nano, Python, PowerShell 7 in Linux, aliases |
| Fresh distribution, WSL not installed yet | 5-7: setup, WSL targets, a name when that distribution exists, mode, Install WSL, Restart now, WinGet packages, default profile (+2 for UEFI when virtualization is off) | the same plus the routine questions above |
| macOS or Linux (`get.sh` alone) | no modes: menu, Nano, PowerShell 7 where installed, aliases; on a Mac Homebrew, Command Line Tools, iTerm2 and Touch ID where they apply | the same |

In every menu Enter takes the default shown in brackets, and the end of input
answers No to a yes/no question, never Yes. You can add the other
environment later by running it again. Run it in
Windows PowerShell or PowerShell 7 as yourself, not as administrator:

```powershell
irm https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.ps1 | iex
```

- WinGet download progress uses the terminal foreground color, rather than
  the Windows accent color; SSC changes no global WinGet setting.
- SSC validates a native, launchable stable PowerShell 7 before deploying
  its profile. Preview remains separate and unchanged. A broken or stale
  registration gets native repair advice; optional tools are skipped when
  PowerShell cannot be used.
- Every change asks first. Only installing WSL itself needs administrator
  rights: `wsl.exe` asks Windows for them, and `get.ps1` never runs elevated.
  The WinGet packages for PowerShell 7 (PowerShell 7, Oh My Posh, Git,
  Fastfetch, zoxide, fzf, eza where it has a native build) are installed for
  your account where the package allows it, as native x64 or ARM64 builds.
- For Zsh, it installs WSL and a distribution if you want them, then runs
  the same release's `get.sh` inside Linux, checked by its SHA-256.
- A new Ubuntu or Debian distribution is set up in one go: SSC checks it and
  installs curl as root before your Linux account exists, the distribution's
  own setup asks for your user name and password, and SSC continues by itself
  as that account (no Linux command to type, no second installer). Your
  password goes only to the distribution's setup and later to `sudo`. Once
  SSC is installed, Zsh becomes that account's login shell, so opening the
  distribution starts SSC, and the summary at the end says so with the shell
  it had. This applies only to the account created in SSC's own first run of
  the distribution (SSC notes it, as root, right after the distribution's
  setup), and only once: if the run stops before (a closed window, a failed
  download), running SSC again finishes it, but SSC never changes it again
  after a restore or after you chose another shell. To go back, run
  `chsh -s /bin/bash` in it; restoring SSC in that distribution through the
  Windows installer gives the account its earlier shell back, unless you
  changed it since. Distributions and accounts you set up before keep their
  login shell; the Windows Terminal profile SSC adds starts its Zsh either
  way.
- Once Zsh is installed and checked, and you added its Windows Terminal
  profile, a separate question (No by default) offers to make it the default
  for new Windows Terminal windows and tabs; with several distributions you
  choose which one. Only the `defaultProfile` setting in Windows Terminal's
  `settings.json` changes, after a copy of the file is saved in
  `%LOCALAPPDATA%\Sexy Shell Config\terminal`; PowerShell and your other
  profiles stay in the list. When SSC cannot tell which Windows Terminal you
  use (more than one installed, or never opened), it changes nothing and
  says how to set it in the Terminal's settings. `-Restore` sets the earlier
  default back, unless you changed it since.
- WSL2 needs hardware virtualization (Intel VT-x or AMD-V/SVM), which is
  switched on in the PC's UEFI settings. When WSL is not installed yet and
  Windows reports it off, SSC says how to get into UEFI: Windows' own way
  (Settings, Recovery, Advanced startup), the usual key for Dell, HP, Lenovo,
  ASUS and MSI PCs, and a Google search link for your PC or motherboard
  model, built from its BIOS information (manufacturer and model only; it is
  only shown). On a PC that starts with UEFI it can also restart straight
  into the UEFI settings: it asks twice ("Restart into UEFI and continue SSC
  after signing back in?", then "This PC will restart now. Have you saved
  all your work?"), and continues the WSL part once after you sign in again.
  If virtualization is still off then, it says so and stops, without a
  second restart. SSC never changes firmware settings itself.
- Options: `-DryRun` changes nothing, `-PowerShell` and `-Distribution NAME`
  choose without asking (both together: both), `-WithTools` adds jq, ripgrep, fd, bat and
  lazygit, and `-Restore` removes SSC's Windows changes (WinGet packages stay,
  with conservative notes and no uninstall commands). `-Restore -Distribution NAME` removes only SSC's Windows Terminal profile
  for that distribution (Linux is restored inside it with `ssc restore`,
  which does this for you); a profile that new tabs open stays until you
  choose another default. `-Restore -PowerShell` removes only the
  PowerShell 7 part (its profile block and files and its Terminal profile)
  and keeps what Zsh in WSL uses: its Terminal profiles, the default
  profile, the fonts and a pending continuation. `-DefaultShell
  show|pwsh|zsh|restore|original` shows or sets which of SSC's profiles new
  Windows Terminal tabs open (`ssc default-shell` in PowerShell runs it):
  `restore` undoes SSC's most recent change, `original` sets back the one
  from before SSC. With `irm | iex`, pass options like this:
  `& ([scriptblock]::Create((irm URL))) -DryRun`. At the end, SSC names
  `ssc restore`, `ssc default-shell restore` and `RECOVERY.txt` (see
  [Offline recovery on Windows](#offline-recovery-on-windows)); when a step
  failed, it prints the full verified `-Restore` command instead.
- When Windows Terminal is installed, SSC offers a profile for each
  environment, with the MesloLGS NF font: **SSC - PowerShell 7**, which
  starts in your home folder, and for a WSL distribution Windows
  Terminal's own profile (**Ubuntu**, with its name and icon) when that
  profile opens your login shell and it is Zsh. SSC then only adds the
  font to it, so the list has no second entry, and an earlier **SSC -
  Ubuntu** that SSC made and you did not change is removed (a default SSC
  set to it moves along; a default you chose keeps it). SSC adds its own
  **SSC - Ubuntu** (or your distribution's name) only when the Terminal's
  profile cannot open SSC's Zsh: another login shell, a hidden profile or a
  changed command line, and says why. Restoring removes only SSC's font,
  never the Terminal's own profile. Profiles from before v1.2.0, called
  *Sexy Shell Config - …*, are renamed when you run SSC again and add them.
- The PowerShell 7 setup also adds **Run with PowerShell 7** to Explorer's
  menu for `.ps1` files, for your account only (#94; on Windows 11 under
  *Show more options*). It runs the script with `pwsh -NoLogo -NoExit -File`,
  so PowerShell's execution policy and its checks of downloaded scripts
  apply as always, and the window stays open afterwards. Double-click,
  the file association, Windows PowerShell's own *Run with PowerShell* and
  machine settings stay as they are. A Store PowerShell is started through
  its app execution alias, so updates keep it working. An action of that
  name that SSC did not write is left alone. `ssc explorer off` removes it
  and keeps it off for later updates, `ssc explorer noexit off` lets the
  window close (`-Explorer show|on|off|noexit-on|noexit-off` in get.ps1),
  and `-Restore` or `-Restore -PowerShell` removes it while it is SSC's.

To review it first, download it and check it against the release's
`SHA256SUMS`. This block runs nothing it downloads, and it stops with an error
when a download or a read fails or the file does not match (files left from an
earlier attempt are removed first):

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $base = 'https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download'
    Remove-Item -LiteralPath ssc-get.ps1, SHA256SUMS -ErrorAction Ignore
    irm "$base/get.ps1" -OutFile ssc-get.ps1
    irm "$base/SHA256SUMS" -OutFile SHA256SUMS
    $line = @(Get-Content SHA256SUMS | Where-Object { $_ -match '^[0-9a-f]{64}  get\.ps1$' })
    if ($line.Count -ne 1) { throw 'SHA256SUMS has no line for get.ps1. Do not run ssc-get.ps1.' }
    if ((Get-FileHash ssc-get.ps1 -Algorithm SHA256).Hash -ne $line[0].Substring(0, 64)) {
        throw 'ssc-get.ps1 does not match SHA256SUMS. Do not run it.'
    }
    'ssc-get.ps1 matches SHA256SUMS.'
}
```

Only after `ssc-get.ps1 matches SHA256SUMS.`, read it and run it from the
file, without changing the execution policy (`-DryRun` first, then without):

```powershell
notepad ssc-get.ps1
& ([scriptblock]::Create((Get-Content -Raw ssc-get.ps1))) -DryRun
```

As with `get.sh`, a checksum from the same release shows that the download is
complete, not who made it (see
[Review the installer](#review-the-installer-before-running-it)). Releases
before v1.2.0 have no `get.ps1`.

### Offline recovery on Windows

The installer keeps the exact release's verified `get.ps1` in
`%LOCALAPPDATA%\Sexy Shell Config\installer`. It reconstructs it from the
checksum-pinned release archive using the same substitutions as the release
workflow. The original bootstrap still trusts the release downloaded over
HTTPS; local checksums detect subsequent changes, not a compromised account
or publisher.

`ssc restore` uses that copy with `-Restore -PowerShell`, and
`ssc default-shell` uses it for Terminal settings. Both verify its SHA-256
and installed version before running the bytes they checked. Next to the
copy, `RECOVERY.txt` holds commands with its checksum embedded, for
recovery without a working SSC profile: undo everything (`-Restore`), undo
only SSC's most recent change of Windows Terminal's default profile
(`-DefaultShell restore`), or set back the default profile from before SSC
(`-DefaultShell original`). After a failed step the installer
prints it in full. It works without the network, including unpublished test
builds. A full `-Restore` removes the file with the copy.

Updates stage a separate immutable copy before deployment, promote the
record atomically, and retain the previous copy. An interruption before the
version marker changes can still use the predecessor. A failed stage or
record replacement does not destroy the active copy. Full restore removes
unchanged recovery copies once there is nothing else to undo; edited copies
stay. Older installations without a copy, or a corrupt/missing copy, need
the same installed release online, verified against `SHA256SUMS`. There is
no fallback to another release. HTTP 404 means assets are unavailable;
a connection failure and a checksum mismatch have separate messages.
`ssc update` still needs the network.

### Programs SSC installed on Windows

Restoring SSC leaves all WinGet programs installed and prints no removal
commands. It shows individual read-only `winget list --id ID --exact`
inspection commands for recognized packages, including shared tools. These
do not establish safe removal. Optional packages may be shared as well;
uninstall side effects, including the unresolved network risk, are not ruled
out for any package. The inventory records successful install IDs, not exclusive
ownership, exact current versions, scopes or instances. A missing command
or a successful package-manager exit is not proof that removal is safe.
Keep PowerShell, Git, unknown IDs and anything shared or uncertain.

Other listed tools are optional to SSC after restore; that does not make
them unused elsewhere. If you independently decide to remove one, first
check its publisher, version, scope and other uses in Windows Settings >
Apps > Installed apps, then remove only that app with its native controls.
Check the result before considering another. There is no bulk cleanup or
network/driver reset. Repair a registered but unusable app through its native
repair/reinstall options before rerunning SSC; SSC does not force-uninstall
it. See #111 for the unresolved Ethernet/DHCP incident; causation has not
been established.

### Removing a distribution SSC installed (optional)

Restoring SSC never removes a Linux distribution. As a separate, optional
step (#107), a full `-Restore` in an interactive window offers to remove a
distribution that SSC itself installed with `wsl --install`:

- **Only SSC's own.** When SSC installs a distribution under a name that
  WSL did not have, it notes that name and WSL's registration GUID for it in
  `%LOCALAPPDATA%\Sexy Shell Config\wsl-created.json`. Only a distribution
  that WSL still registers with exactly that name and GUID is offered. One
  installed before this version, by hand, imported, renamed or installed
  again under the same name is never offered: manage it with `wsl` yourself.
- **Permanent.** `wsl --unregister` deletes the whole installation: every
  file, account, program and setting in it, not only SSC. SSC says whether it
  is WSL's default distribution (WSL then uses another one, or none) and
  whether it is running (removing it stops what runs in it).
- **Asked three times.** First "Delete NAME and all of its data? [y/N]"
  (Enter keeps it). Then whether to export it first with `wsl --export` to a
  file you choose (Enter: `NAME-backup-DATE.tar` in your user folder); an
  existing file is never overwritten, and a failed export stops the removal.
  An export is not a tested backup: `wsl --import` brings it back as a new
  distribution. Last, you type `DELETE NAME` exactly; anything else keeps
  it.
- **Checked again.** Just before `wsl --unregister NAME`, SSC checks that the
  registration is still the one it noted, and afterwards that WSL no longer
  has it. WSL removes by name, so a change made in the moment between that
  check and the removal cannot be ruled out. A failed or unclear result is
  reported, never retried, and the note stays.
- **Never by itself.** `-Restore -PowerShell`, `-DryRun` (it only says it
  would ask), a window without a person at the keyboard, the automatic
  continuation after a restart and `ssc restore` never remove a
  distribution, and installing or updating never offers it.

To remove a distribution yourself: `wsl --export NAME FILE.tar` for a copy,
then `wsl --unregister NAME`.

## Review the installer before running it

Download `get.sh` and `SHA256SUMS` from the release, check `get.sh` against
its line in `SHA256SUMS`, read it, and run it:

```sh
curl -fLO https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh
curl -fLO https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/SHA256SUMS
grep ' get.sh$' SHA256SUMS | shasum -a 256 -c    # macOS
grep ' get.sh$' SHA256SUMS | sha256sum -c        # Linux
bash get.sh
```

`SHA256SUMS` also lists the release archive, so checking the whole file needs
the archive next to it ([manual installation](#manual-installation-from-a-release-or-checkout)).

What the checks mean:

- `get.sh` contains the SHA-256 of the release archive it was built for. It
  checks the downloaded SSC archive before running anything from it, and stops
  if it does not match. From v1.2.0, this happens before Homebrew,
  Apple's Command Line Tools and Python are installed; in v1.1.0 those steps
  run first. They come from Homebrew, Apple and your distribution, and
  Homebrew's package has its own signature check.
- A checksum shows that a file is intact and matches the expected hash. When
  the checksums come from the same release as the file, they are not an
  independent proof of who published it.
- On a Mac, Homebrew's package is additionally checked for Apple notarization
  and Homebrew's Developer ID signature.

No check guarantees complete security; reading the installer is the best way
to know what it does.

## Manual installation from a release or checkout

Needs Bash and Python 3.9 or later. On a Mac, Homebrew must already be
installed (`get.sh` installs it for you).

```sh
version=v1.2.0
curl -fLO "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/ssc-$version.tar.gz"
curl -fLO "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/SHA256SUMS"
grep "ssc-$version.tar.gz" SHA256SUMS | shasum -a 256 -c
tar -xzf "ssc-$version.tar.gz" && cd "ssc-$version"
./install.sh --dry-run
./install.sh install
```

If files SSC manages already exist, review the dry run and run again with
`--yes` to allow the backup and replacement. The installer does not change
your login shell; run `exec zsh -l` to start using SSC. From a checkout,
`./install.sh update`, `./install.sh restore` and
`./install.sh recover [--dry-run]` do what `ssc-update`, `ssc-restore` and the
recovery offer do.

Options:

- `--with-tools` adds Python, toilet, jq, ripgrep, fd, bat, lazygit and
  Docker (Docker Desktop on macOS; launch it once to finish its setup). On
  Linux a working Docker CLI, including Docker Desktop's WSL integration, is
  reused.
- `--extras` / `--no-extras` and `--force-nano` / `--no-force-nano`: see
  [Using SSC](USAGE.md).
- `--import-aliases` / `--no-import-aliases`: import the aliases of your
  configuration from before SSC, or not, without asking. Without either, a
  first installation in a terminal asks if there are any; without a terminal,
  nothing is imported. See
  [Your aliases from before SSC](USAGE.md#your-aliases-from-before-ssc).
- `--skip-deps`: provide the dependencies yourself. The shell skips missing
  optional integrations.

## Update

Type `ssc-update` to update SSC to the latest release. It downloads the
release's `get.sh`, which checks the archive's SHA-256, and keeps your
choices (Nano, extras, startup tips) and `~/.zshrc.local`. If SSC is already up
to date, it says so. It never runs in the background and does not upgrade
other software. Afterwards it shows the old and new version and where the
backup is, or that none was needed.

## Pre-releases for testing

Before some releases, the maintainer may publish a pre-release for testers,
tagged `vX.Y.Z-beta.N` or `vX.Y.Z-rc.N` and marked as a pre-release on GitHub.
Neither `ssc-update` nor the update notice offers one, and the `latest` links
never lead to one: you install it only with its own tag. Use a computer whose
configuration you can lose, or one with a backup of your own, and read the
pre-release's notes for what it is meant to test. What to test and how to
report it: [Testing a pre-release](BETA_TESTING.md).

Install it, or update an installation to it, with that release's `get.sh`:

```sh
version=vX.Y.Z-beta.N   # the pre-release's tag
curl -fLO "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/get.sh"
curl -fLO "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/SHA256SUMS"
grep ' get.sh$' SHA256SUMS | shasum -a 256 -c
bash get.sh            # a first installation
bash get.sh --update   # an existing installation
```

On Windows, use that release's `get.ps1` the same way (see [Windows](#windows)):
in the checking block, set `$base` to the pre-release's folder, then run the
file as shown there.

```powershell
    $base = 'https://github.com/Hype-Cloud/sexy-shell-config/releases/download/vX.Y.Z-beta.N'
```

While it is installed, `ssc update check` says it is newer than the latest
release, and `ssc-update` changes nothing. Once a release newer than the
pre-release is out (`vX.Y.Z` itself is newer than its betas and release
candidates), the notice offers it and `ssc-update` installs it as usual.

To go back to the latest release before then, type `ssc-restore` first: the
pre-release's own installer brings back your shell from before SSC. Then
install the latest release as usual. Always restore first: v1.1.0 and earlier
installers do not check what is installed, and later ones refuse to install
over a newer version.

## Cancel

Press **Ctrl+C**, or type **X** at a question. Once configuration changes have
started, cancelling rolls back the shell configuration changes of that
attempt, including Apple Terminal profile fonts. Already installed packages and
fonts may remain.

If the terminal closes or the process is killed before the rollback finishes,
the next run of the installer offers to recover.

## Backups

Before SSC replaces your shell configuration, it saves the files it is about
to change in `~/SSC Backups`, in a new folder named after the time and the
reason, for example `2026-11-25_14-30-00_pre-update`. The first installation's
backup ends in `_pre-install`. Nothing is overwritten.

Each folder holds the managed files (`home/`, with
`.ssc-imported-aliases.zsh` if you imported aliases), the SSC settings that belong to
them (`ssc-data/`), `backup.json` with the original permissions, and a
`README.txt` that explains how to go back to that configuration by hand.
Backups stay on your computer, are private to your user and never include your
shell history or `~/.zshrc.local`. If a backup cannot be written, SSC changes
none of your shell configuration. What the installer did before that backup
(Homebrew, Apple's Command Line Tools, Python, Touch ID for sudo) is not part
of it and stays; see [What the installer does](#what-the-installer-does).

## Restore

Type `ssc-restore` to restore your original shell configuration, the one from
before the first SSC installation, including the original file permissions.
It asks first. If the shell no longer starts, the same works from any
terminal, offline:

```sh
~/.local/share/ssc/installer/install.sh restore
```

A backup folder holds the configuration from just before one change;
`ssc-restore` returns to the configuration from before the first SSC
installation. Homebrew, packages, fonts, apps and the Oh My Zsh checkout that
SSC installed stay installed. Your `~/.zshrc.local` stays in place.

At the end, just above the command that reloads the shell, restore lists what
SSC installed that is still there, with standard commands to remove it
yourself if you want to. Restore never runs them and asks nothing; your
restored shell does not need them. For example, on Ubuntu:

```text
Installed by SSC
Still on this computer:
  APT packages: eza, fastfetch, fzf, git, zoxide, zsh, zsh-autosuggestions, zsh-syntax-highlighting

Your restored shell does not need these removed. To remove them anyway, run what you want of:
  sudo apt-get remove eza fastfetch fzf zoxide zsh-autosuggestions zsh-syntax-highlighting
APT keeps their configuration files and the packages they pulled in.
These remove only the listed items, not your own files. SSC recorded them when it installed them: leave out any that you have since reinstalled yourself or that other programs now use.

Left out of these commands: git (other installed packages depend on it); zsh (your restored shell configuration runs in it).
```

- **Only what SSC installed:** SSC records a package, app or font when it
  installs it and it was not there before (`~/.local/share/ssc/inventory.json`).
  What you had before, what a package pulled in as a dependency, and anything
  SSC cannot trace is never offered. Installations from before SSC 1.1 have
  no record: restore says so and suggests nothing for them. The record shows
  what SSC installed, not who owns a package today: if you removed something
  and reinstalled it yourself between two SSC runs, leave it out. If the
  installation stops before the installer starts (for example, the download
  fails after Homebrew or Python was installed), those are not recorded and
  are never offered.
- **Checked when restore runs:** only items still installed are listed. APT
  simulates each removal (`apt-get -s`, which changes nothing) and Homebrew's
  dependency list is read: an item that something else needs, Zsh (your
  restored configuration and the next step use it), Python (SSC's
  installer needs it) and the CA certificates (other programs' secure
  connections rely on them) stay out of the commands with the reason. APT items are
  offered only when the simulation removes exactly them and installs
  nothing. Fonts are offered only on a Mac, in `~/Library/Fonts`, while they
  are exactly the files SSC copied.
- **When a check fails:** if a package manager query fails or SSC cannot
  read its record, restore says so and suggests no command for what it could
  not check. The restore itself still succeeds.
- **Per channel:** APT on Ubuntu and Debian (also in WSL: only the Linux
  packages, never Windows), the native Homebrew (`/opt/homebrew/bin/brew`) for
  formulae and casks on a Mac, `rm --` for the font files. iTerm2 gets its own
  command so you can keep it; it never removes iTerm2's settings (no `--zap`).
  No command purges settings, forces, ignores dependencies or runs
  `autoremove`.
- **No command for Homebrew itself or Apple's Command Line Tools:** other
  software uses them. Restore points to Homebrew's own uninstall instructions.
- SSC's own folders (`~/.local/share/ssc` and `~/SSC Backups`) are yours to
  delete when you no longer need them.
`~/.ssc-imported-aliases.zsh` is removed only if you did not change it. If you
edited a managed file and still want to restore, run
`./install.sh restore --yes` from the installer copy to save those edits first.

Keep the installer's data directory (`~/.local/share/ssc`) for restore and
recovery.


### Native Terminal icon resources

SSC uses a local icon declared by the exact installed MSIX package manifest
when the PowerShell package family or WSL registration package family can be
resolved unambiguously. Scale-qualified image assets are supported. It adds
icons only while writing an unchanged SSC-owned fragment; user-edited
fragments and native settings icon overrides stay untouched. There are no
icon downloads or undocumented Windows Terminal resource paths. A modern
(`.wsl`) distribution has no package: WSL itself writes its Terminal
profile with the icon the distribution ships, and SSC reads that profile
only to reuse its local `.ico`/`.png`, and only when it names the exact WSL
registration. Imported WSL instances with neither source and non-MSIX
PowerShell retain Terminal's fallback icon. These cases and actual dropdown
rendering still require physical validation (#109).

Implementation references: Microsoft's [Terminal profile icon setting](https://learn.microsoft.com/en-us/windows/terminal/customize-settings/profile-settings)
and [MSIX icon qualifiers](https://learn.microsoft.com/en-us/windows/apps/design/style/iconography/app-icon-construction);
WSL's [custom distribution guide](https://learn.microsoft.com/windows/wsl/build-custom-distro) for the shortcut icon and generated Terminal profile.
# Continuing an interrupted Windows installation

Run the Windows installer normally to detect a recorded unfinished setup.
Choose Continue (the default), cancel without changing the saved work, or
explicitly discard the pending record and start a new setup. Completed core
targets stay installed. A scripted ordinary rerun asks for an interactive
decision rather than silently continuing another scope.

The pending record pins the exact local recovery installer and release bytes.
SSC prints its complete checksum-checked `-Resume` command before a platform
restart; keep it if automatic continuation is unavailable. The preferred
RunOnce trigger executes a local loader under your existing execution policy;
SSC does not bypass policy. A failed/missing trigger or interrupted resume
does not consume pending work. Network access is not needed to execute the
verified local copy, although unfinished dependency downloads still need it.
Different accounts, altered copies/pins or replaced WSL registrations are
refused. Do not delete recovery files or edit the record to bypass a refusal.

If all core targets completed before an interruption of optional Windows
integration, resume reports that boundary without installing another target;
choose a new explicit setup to revisit optional Terminal/font questions.
Physical clean-Windows reboot/UEFI validation remains required (#90/#72).
