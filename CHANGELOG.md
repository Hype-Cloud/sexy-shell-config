# Changelog

## v1.2.0

SSC can now set up PowerShell 7 next to Zsh on macOS and Linux, installs on
64-bit ARM Ubuntu and Debian, and can let `sudo` accept Touch ID on a Mac.
On Windows, a new installer sets up PowerShell 7 natively and Zsh in WSL2.
The install command reports a failed download, the installer checks the
release archive before it installs anything else, and an update stopped at
any point keeps a working configuration. As before, nothing is downloaded,
installed or removed without being asked, and nothing about you or your
computer is sent.

- Zsh's `ssc logo background off` shows a colored distribution glyph on a
  neutral segment; `on` retains the existing colored segment, still the
  default (#109). The choice persists independently of monochrome mode and
  preserves personal Powerlevel10k colors.

- Windows keeps the small Fastfetch logo with the full information layout,
  following physical visual feedback (#109). WinGet progress uses the
  terminal foreground per invocation instead of the Windows accent color.

### Windows installer (#6, #38)

`get.ps1` is attached to each release from v1.2.0 on, next to `get.sh`, and
listed in `SHA256SUMS`. It runs in Windows PowerShell 5.1 and PowerShell 7,
never elevated itself, on Windows on x64 and ARM64.

- `get.ps1` prepares Windows for SSC and hands over to `get.sh` inside WSL2,
  which stays the only code that configures Zsh. It asks before each change:
  WSL itself (`wsl.exe` asks for administrator rights), a Ubuntu or Debian
  distribution, one automatic continuation after a restart, the MesloLGS NF
  fonts and a Windows Terminal profile. `get.sh` is checked by its SHA-256
  before it runs. `get.ps1 -DryRun` changes nothing.
- The Windows installer asks first which setup you want (#6): Zsh +
  PowerShell (recommended: PowerShell 7 first, then Zsh in WSL2), PowerShell
  only (WSL is not used or changed) or Zsh only (PowerShell's profile is not
  changed), then which distributions when there are several. Once Zsh is
  installed and checked, a separate question (No by default) makes its
  Windows Terminal profile the default for new windows and tabs: only
  `defaultProfile` changes, after a backup, and `-Restore` sets the earlier
  default back unless you changed it since.
- Windows `ssc restore` and `ssc default-shell` use a verified local copy
  of the installed release's `get.ps1` offline, including unpublished test
  builds (#107). Updates stage an immutable copy, atomically promote its
  record and preserve the predecessor through interruption. Printed manual
  recovery commands verify bytes before execution too.
- `get.ps1 -Restore -PowerShell` removes only the PowerShell 7 part on
  Windows and keeps what Zsh in WSL uses (#94).
- `get.ps1 -DefaultShell show|pwsh|zsh|restore` shows or sets which of SSC's
  Windows Terminal profiles new tabs open, with the same backup and record as
  the setup's question (#94).
- When WSL still has to be installed and hardware virtualization is off
  (#89, #90), the Windows installer says how to get into UEFI (Windows' own
  way, the usual key for Dell, HP, Lenovo, ASUS and MSI, a search link for
  the PC or motherboard model) and, after two confirmations, can restart
  into the UEFI settings and continue once after you sign in. It checks
  again then, and never offers a second restart in that run. SSC never
  changes firmware settings.
- The WSL menu lists existing distributions and fresh installations apart
  (#93). `A`, in the existing group, takes every existing distribution and
  never installs one; it can be mixed with numbers (`A,3`) to add a fresh
  installation, and an answer that is not valid is refused whole.
- A new Ubuntu or Debian distribution goes from download to SSC's Zsh in one
  run (#93): SSC prepares it as root before your account exists (system
  check, curl), its own first-run setup asks for your user name and password,
  and SSC continues by itself as that account, with no Linux command to type.
  Zsh then becomes that new account's login shell, and the summary says so
  (`chsh -s /bin/bash` undoes it; a restore through the Windows installer
  gives the earlier shell back unless it was changed since). Only the account
  created in SSC's own first run is changed, once; an interrupted run is
  finished by the next. Nothing in the distribution's own setup is changed or
  skipped; SSC's one-shot file in `/etc/profile.d` (one per run) acts only in
  the session SSC started and is removed right after. SSC's Windows Terminal profile starts
  Zsh also in distributions that keep another login shell.
- `get.ps1 -Restore` undoes only these Windows parts, and only what SSC
  recorded as its own: a font or Terminal profile that was there before SSC,
  or that changed since, stays. Inside Linux, `ssc restore` applies as usual.
- The Windows installer (`get.ps1`) lists what it can configure: PowerShell 7
  on Windows, and Zsh in each WSL2 Ubuntu or Debian distribution. Pick one or
  more by number (`1,2`, `1 2`, `12`), `A` for all or `X` to cancel.
  `-PowerShell` and `-Distribution NAME` choose without the list.
- PowerShell 7 on Windows needs no WSL. SSC lists the missing tools, and after
  one yes installs them with WinGet as native builds for the computer's CPU
  (PowerShell 7, Oh My Posh, Git, Fastfetch, zoxide, fzf, and eza where it has
  one), for your account where the package allows. It then loads SSC's profile
  from a marked block at the top of your PowerShell profile, so your own
  settings still win. `get.ps1 -Restore` removes the block and leaves all
  WinGet programs installed, with conservative per-package notes and no
  uninstall commands (#111). WinGet gets `--no-upgrade`, so a
  tool that is installed but not found on PATH is left as it is (#74).
- `get.ps1 -WithTools` adds optional tools to PowerShell 7 on Windows, like
  `--with-tools` on macOS and Linux: jq, ripgrep, fd, bat and lazygit, native
  x64 and ARM64 builds installed for your account (#67). One that cannot be
  installed is reported, and the profile is still set up. Python, toilet and
  Docker are not part of it on Windows.
- Windows on ARM (ARM64) is supported, for PowerShell 7 and for WSL2 (with
  Ubuntu and Debian on ARM64). eza has no ARM64 build yet; the profile lists
  files without it. Tested automatically on x64 and ARM64 runners; not yet on
  a real computer.
- SSC's PowerShell files and profile block are written atomically and only
  when the profile is still what SSC read, so an edit made meanwhile is never
  overwritten and an interrupted write leaves the old profile. Restore takes
  out only the block and files exactly as SSC wrote them; anything else stays,
  restore says so and ends with an error, and a later `-Restore` tries again.
- SSC's Windows Terminal profiles are called **SSC - PowerShell 7** and
  **SSC - Ubuntu** (or the distribution's name) instead of *Sexy Shell
  Config - …*; profiles added by earlier versions are still recognized, and
  running SSC again renames them, also the copy of the old name that Windows
  Terminal keeps in its own settings (a name you gave the profile stays). The
  PowerShell 7 profile starts in your home folder instead of
  `C:\Windows\System32`.
- The installer's last lines name the Terminal profile to choose and give a
  restore command you can type after `irm | iex`
  (`& ([scriptblock]::Create((irm …/get.ps1))) -Restore`), instead of "run
  this command with -Restore". The same goes for the message after a WSL
  restart is scheduled.
- When WinGet reports a package as already installed but its command is not
  there (an uninstall entry left without its program), SSC says exactly that
  and how to remove the entry, instead of "was installed, but its command is
  not found".

- After a full `get.ps1 -Restore` in an interactive window, SSC offers to
  remove a WSL distribution that it installed itself (#107): only one whose
  WSL registration still matches the name and GUID SSC noted when it
  installed it, after a question that defaults to No, an optional
  `wsl --export` to a file you choose and `DELETE NAME` typed exactly.
  Restoring never needs it; nothing else removes a distribution.

### Installation (#58)

- The install command ends with an error when the download fails, instead of
  ending without one and running nothing. Same command otherwise:
  `bash -c "$(curl -fsSL …/get.sh || echo exit 1)"`.
- Checking `get.sh` before running it checks only its own line of
  `SHA256SUMS`, so it works without downloading the release archive too.
- The first commands the installer shows at the end no longer run your own
  `~/.zshrc.local` or plugins to find them: only SSC's part of `~/.zshrc`
  runs, and your file is read as text, as for the startup tip. A startup
  folder that hangs no longer holds up the installer (20 seconds at most).

### Zsh startup folder (#58)

- When Zsh reads its startup files from another folder than your home
  (`ZDOTDIR`, exported or set in `~/.zshenv`), the installer says so and stops
  before its first question, instead of installing a configuration Zsh never
  loads. SSC reads `~/.zshenv` and runs nothing of it. VS Code's terminal,
  which exports a temporary `ZDOTDIR`, is no longer refused.

### PowerShell 7 on macOS and Linux (#38)

- Where PowerShell 7 (`pwsh`) is installed, the first installation asks
  whether to set it up too: the same prompt, shortcuts and system overview,
  loaded from a marked block at the top of PowerShell's own profile, so your
  settings still win. Zsh stays your shell. `ssc update --powershell` or
  `--no-powershell` changes the choice later; it is remembered.
- Updating from an earlier release asks the same question once (#71), and
  so does the installer's "Install or update" over an existing installation,
  which is how the Windows installer runs it in a chosen WSL distribution
  (#70). Yes sets PowerShell 7 up afterwards, as a step of its own: if that
  step fails, the update stays done and SSC says how to try again.
- The profile change is part of SSC's usual backup and rollback, and
  `ssc restore` takes it out again, also without `pwsh`. SSC changes only
  what is still as it wrote it: an edited block, a changed SSC file or a
  linked profile stays, with a note.
- On a Mac, Oh My Posh comes from Homebrew. Ubuntu and Debian have no package
  for it, so PowerShell keeps its own prompt there unless you install it.
- If Homebrew cannot install Oh My Posh, the Zsh setup still goes on: SSC
  installs it on its own after Zsh's packages and says so.
- PowerShell 7 is ready for everyday work (#88): `ssc help`, `ssc tips` and
  `ssc reload` (also as `tips` and `reload` where the names are free), with
  help and tips listing only what works in that PowerShell; `ssc aliases`,
  `edit`, `update`, `restore` and `touch-id` as in Zsh. `ssc reload` reloads
  SSC in the same PowerShell process and keeps your commands and prompt.
- The PowerShell prompt starts with a `PS` label, readable without colors.
- PowerShell 7 gets Zsh's `ec`, `myip` (asks api.ipify.org only when you run
  it) and the full name `sexy-shell-config`; `gp` stays PowerShell's own
  where that alias exists (#94). `ssc tips` reads PSReadLine's actual key
  bindings and has native PowerShell examples. On Windows, `admin` opens an
  administrator PowerShell 7 in a new window (Windows asks first), the
  prompt shows **ADMIN** when elevated, and tips list a few commands that
  need it (`sfc`, `DISM`) without ever running them.
- On Windows, PowerShell 7's `ssc update`, `ssc restore` and `ssc
  default-shell` work natively (#94): each runs the release's `get.ps1`,
  checked against the release's `SHA256SUMS`. `ssc restore` removes only the
  PowerShell 7 part, and `ssc shell zsh [distribution]` opens SSC's Zsh in
  WSL in the same tab. On Windows, `ssc default-shell restore` undoes SSC's
  most recent change of Windows Terminal's default profile and `restore
  --original` sets back the one from before SSC; `ssc default shell` is the
  same command, and `RECOVERY.txt` holds both without SSC loaded.
- `ssc restore` (and `ssc-restore`) asks `[Y/n]`: Enter is yes when you
  type it, n cancels, anything else asks again, and a pipe or the end of
  input never counts as yes (#107). `ssc restore --all` on Windows still
  needs an explicit yes.
- The Windows installer's default-profile question names what new tabs open
  now by what it is (`Windows PowerShell 5.1` only when that profile is
  positively Windows PowerShell), and its summary rows start at the
  heading's margin with no blank lines between them (#108).
- PowerShell 7 on Windows keeps a pasted block of several lines as one
  input that runs once, instead of running each line with a new prompt
  (#110); `ssc shell paste off` keeps PowerShell's own behavior.
- `ssc default-shell zsh` (from PowerShell or Zsh) and the replacement
  picker of a default-shell restore name what new tabs open now in their
  keep line, or leave the name out when it is unknown, instead of a
  `(default)` placeholder (#108).
- Recommended setup does not ask again which profile new Windows Terminal
  tabs open when they open SSC's Zsh for a chosen environment already; it
  says so and names `ssc default-shell` (#115). Custom still asks.
- Recommended setup keeps your editor: an editor of your own (`VISUAL`,
  `EDITOR` or Git's `core.editor`) or an earlier SSC answer stays, and Nano
  becomes the editor only where neither exists (#115).
- PowerShell: `ssc logo label off` hides the prompt's PS label, `on` shows
  it again (shown by default) (#109).
- USAGE.md says how to use SSC's font in VS Code's integrated terminal
  (`terminal.integrated.fontFamily`); SSC does not change VS Code's
  settings (#109).
- Windows: the PowerShell 7 setup adds **Run with PowerShell 7** to
  Explorer's menu for `.ps1` files, for your account; the window stays open
  after the script. `ssc explorer off` and `ssc explorer noexit off` turn
  it or the open window off, also for later updates, and restoring removes
  it (#94).
- `ssc vscode on` sets MesloLGS NF in VS Code's integrated terminal, so the
  prompt's icons show there too (#109): one line in VS Code's user
  `settings.json`, only where no font is set, never asked during
  installation. `ssc vscode off` and a full restore take it out again.
- In SSC's Zsh in WSL, `ssc pwsh win` or `ssc pwsh local` opens PowerShell 7
  on Windows or the one installed in the distribution for one switch, and
  `ssc pwsh --default [win|local]` / `--reset-default` chooses which one
  `ssc pwsh` opens there (Windows' unless you choose `local`; shortcuts
  `pwshl`, `pwshdl`, `pwshrd` where the names are free) (#94).
- PowerShell's `ssc reload` finds programs installed since the window
  started (Fastfetch after an update in the same window, #94): it lists PATH
  again and adds the saved PATH entries the window lacks, only on reload.
- `ssc shell pwsh` and `ssc shell zsh` switch the current tab between Zsh and
  PowerShell 7 and back to the same shell, without stacking shells.
  Between Windows' PowerShell 7 and Zsh in WSL the tab's title says which
  shell it is (`PowerShell 7 (Windows)`, `Zsh (Ubuntu)`) instead of a
  program path, and is set back on the way back (#109).
- `ssc default-shell [pwsh|zsh|restore]` chooses the shell new Apple Terminal
  tabs open, only when you ask, and restores your earlier setting unless you
  changed it yourself since. `--login` changes the account's login shell.
- PowerShell starts faster: SSC's profile loads in about 240 ms instead of
  about 380 ms on an Apple Silicon Mac (shortcut names are checked without
  PowerShell's slow command search).
- PowerShell 7 shows one short startup tip below the system overview, like
  Zsh (#94): about 35 tips, each only where what it names works in that
  PowerShell (the platform, installed tools such as zoxide or fzf, your own
  key bindings and command names, administrator or not), in Zsh's colors and
  layout, with Zsh's footer (`More: tips · Disable: tips off`, plus the key
  that clears the screen when one is bound). `tips off` and `tips on` (or
  `ssc tips off|on`) are remembered apart from Zsh's setting. No tip in
  scripts or without a terminal, and no colors with `NO_COLOR`. `ssc tips`,
  help and aliases use the same colors.
- PowerShell 7's prompt has Zsh's shape: a rounded start, rounded joins and
  a pointed end after the folder (or the Git branch). The folder shows only
  where its path starts (`~` for home, or the drive) and its last part
  (`~\…\my-project`, `C:\…\System32`), so the prompt stays short in narrow
  windows; `pwd` still shows the full path, and a startup tip in PowerShell
  and Zsh says so. An empty line separates the prompt from the output before
  it, as in Zsh. On the right, as in Zsh: the exit code of a failed command
  and the duration of one that took 3 seconds or more. (A clock there was
  dropped again: resizing Windows Terminal stretched it into gray bars on
  earlier prompts, #109.)

### Dependencies (#74)

- Every pin and package name the installer uses (the Oh My Zsh,
  Powerlevel10k and fzf commits, the Fastfetch package and its checksums, the
  Homebrew, APT and WinGet package names) is in one reviewed file,
  `dependencies.json`, in the release archive. Their values did not change.
  A damaged file stops install and update before anything changes; restore
  does not need it.
- Installing without `--with-tools` upgrades nothing: the setting SSC gave
  Homebrew for that was not one Homebrew knows, so it now uses Homebrew's
  documented `HOMEBREW_NO_INSTALL_UPGRADE`.
- `python3 ~/.local/share/ssc/installer/dependencies.py observe` shows,
  without changing anything, which versions are installed, whether SSC
  installed them and where each command comes from. It prints no paths.
- Before it writes your shell configuration, the installer checks what the
  new shell will find (#75): Zsh must start, or nothing is changed; fzf's
  keys, zoxide, eza with icons and the system overview are each tried the way
  the shell uses them, and any that will not work is named with what to do.
  One that is installed but broken is left off by the new shell (no `cd`,
  `ls` or startup errors) until it is updated or replaced. The check only
  reads and takes a fraction of a second.
- SSC can now move its own Oh My Zsh, Powerlevel10k and fzf checkouts to a
  new pinned commit safely (#76). The new commit is downloaded and checked
  next to the old one and swapped in together with your configuration; a
  failure or an interruption puts the old one back, also without the
  network (`ssc-restore` / `install.sh recover`). A checkout that you changed
  or that SSC did not make is left exactly as it is. This release changes no
  pin.

### Ubuntu and Debian on ARM64 (#38)

- SSC installs on 64-bit ARM (aarch64) Ubuntu and Debian as on x86-64. Where
  APT has no Fastfetch (Ubuntu 24.04), it uses the official ARM64 package,
  verified by its checksum. Tested automatically in Ubuntu 24.04 and 26.04 and
  Debian 13 containers on native ARM64; not yet by hand or under WSL2.
- 32-bit systems are refused before anything is installed, also on a 64-bit
  kernel.

### Pre-releases for testing (#72)

- The release workflow accepts `vX.Y.Z-beta.N` and `vX.Y.Z-rc.N` tags and
  marks their draft releases as pre-releases, so GitHub's latest release, and
  with it `ssc update` and the update notice, stays on the last stable version.
- An installed pre-release is recognized: the update notice and
  `ssc update check` order versions as beta, then rc, then the release.
- `ssc update` never steps back to an older release: with a pre-release newer
  than the latest release it says so and changes nothing. A release's own
  `get.sh` does the same, and its menu refuses to install over a newer
  version, pointing to `ssc-restore` first.
- [Installation](docs/INSTALLATION.md#pre-releases-for-testing) has the
  versioned commands for testers and the way back to the latest release.
- [Testing a pre-release](docs/BETA_TESTING.md) is the testers' checklist:
  eleven scenarios with what should happen, what never to share, and a
  **Pre-release feedback** issue form that asks for the version, scenario,
  system and CPU.
- [SECURITY.md](SECURITY.md) says how to report a security problem privately,
  what to report here and what belongs to the tools SSC installs.

### Touch ID for sudo (#34)

- `ssc touch-id on` (macOS 14 and later) lets `sudo` accept Touch ID, with
  Apple's own line in `/etc/pam.d/sudo_local`. Opt-in; the password keeps
  working, and `ssc touch-id off` removes only SSC's line. Restore leaves it
  on and shows how to turn it off.
- The first installation asks "Enable Touch ID for sudo? [y/N]", only on a
  Mac where Apple's LocalAuthentication says Touch ID can be used (also with a
  Magic Keyboard) and it is not on yet. It uses the password Homebrew or the
  Command Line Tools asked for; otherwise it asks once, at the end.
  `--touch-id` and `--no-touch-id` decide without asking.
- The installer downloads and verifies the release archive before installing
  Homebrew, so that step can use the archive's `touch_id.sh`.
- Turning it on or off fails closed (audit SSC-A01, #48): SSC first saves
  `sudo_local` in `~/SSC Backups` (also when turning it off), checks every
  read and write of the new file, and writes it as root only if `sudo_local`
  is still what SSC read, so an edit made meanwhile is never overwritten. Off
  removes the file only when it is exactly the one SSC created. If the
  result cannot be confirmed, SSC says what the file holds now and where the
  copy is.

### Safer updates (audit SSC-A03, #48)

- The installer copy that SSC keeps for `ssc restore` is now swapped under
  the same lock as the configuration, so two updates at once take turns. If
  an update stops at any point, even between writing the configuration and
  recording the new version, the next run keeps the copy that wrote the
  configuration, so `ssc restore` and later updates can read it.

## v1.1.0

SSC now has one `ssc` command, keeps your aliases from before it, says when a
new release is out, lists what it installed after a restore and colors the
prompt logo on Ubuntu and Debian. Nothing is downloaded, installed or removed
without being asked, and nothing about you or your computer is sent.

### What SSC installed, after a restore (#16)

- Restore now ends, just above the command that reloads the shell, with a
  short list of what SSC installed that is still on the computer, and
  standard commands to remove it yourself: `apt-get remove` on Ubuntu and
  Debian (also in WSL), the native Homebrew's `brew uninstall` on a Mac, and
  `rm` for the fonts. iTerm2 has a command of its own. Restore never runs them
  and asks nothing.
- Only what SSC installed and that was not there before is listed, from a
  record SSC now keeps; dependencies, Zsh, Python, the CA certificates and
  anything another installed program needs stay out of the commands, with the
  reason. When a
  check fails, restore says so and still succeeds. Homebrew itself and Apple's Command Line Tools get guidance,
  not a command. Installations from before this version have no record and
  restore says so.

### Update notices (#12)

- When a newer stable release is out, the startup screen says so in one short
  line below the tip, with the commands to update, to skip that release
  (`ssc update dismiss`) and to turn notices off (`ssc update notify off`).
  `ssc update check` checks by hand. Nothing is downloaded or installed
  automatically; `ssc update` works as before.
- At most once a day an interactive terminal asks GitHub in the background
  which release is the latest. Nothing about you or your computer is sent,
  startup never waits for it and nothing prints over the prompt. Failures
  are quiet and back off; turning notices off stops the requests. Scripts,
  non-interactive shells, SSH sessions and installations from a folder never
  check by themselves.
- PowerShell 7 shows the same notice and has the same `ssc update check`,
  `dismiss` and `notify on|off` commands (#94). On macOS and Linux it shares
  its settings with Zsh. On Windows it offers only a release that has the
  Windows installer, runs the check in a separate background process and
  keeps its files in `%LOCALAPPDATA%\Sexy Shell Config\updates`, which
  `get.ps1 -Restore` removes.
- On Windows, `ssc update` in PowerShell 7 also updates SSC's Zsh in WSL
  (#94): it lists PowerShell 7 and each distribution where SSC's Zsh is set
  up and updates all of them on Enter, or the ones you choose; with only
  PowerShell it asks nothing. `--all`, `--current` and `--wsl NAME` choose
  without asking; in a script, plain `ssc update` updates only PowerShell.
  Each runs that environment's own update, and one failing does not stop the
  others.

### Keep your aliases (#10)

- If the `~/.zshrc` that SSC replaces has aliases, the first installation asks
  whether to keep them, and only then. They go into
  `~/.ssc-imported-aliases.zsh`, which loads after SSC's shortcuts and plugins
  and before `~/.zshrc.local`: yours win over SSC's, and `~/.zshrc.local` still
  wins over both, also with a `NAME()` function. One question, Yes by
  default, names conflicts with SSC and its plugins without showing values;
  `s` keeps SSC's versions, leaving yours in the file, turned off.
- Only plain, fixed `alias NAME=VALUE` lines are imported, with exactly their
  meaning. Conditional, computed, multi-line, global and suffix aliases are
  skipped and listed by line, as are aliases removed later (`unalias -a`,
  `unalias -m`, `unhash -a`, `disable -a`, `eval`, computed names) and values
  that Zsh options could change. The old configuration is read as text and
  never run. An alias above a line that may change any alias, such as
  `eval "$(zoxide init zsh)"`, is listed with that line's number and command.
- The file is loaded only as a plain file, not a link, that is yours and that
  nobody else can change. Its comments cannot carry code, whatever the paths.
- Without a terminal nothing is imported; the installer shows how to do it
  later, with an SSC command that no other program or setting of yours has
  taken (#11). `--no-import-aliases` declines.
  Existing installations get that hint once at their next update.
- The file is written with the installer's backup and rollback, never
  overwritten, and removed by `ssc-restore` only while unchanged.

### One `ssc` command, and shortcuts that never take your names (#11)

- Every SSC command now also works as `ssc COMMAND`: `ssc tips`, `ssc status`,
  `ssc aliases`, `ssc edit`, `ssc reload`, `ssc update`, `ssc restore` and the
  new `ssc help`, which lists them with the shortcut that works in this shell.
  `sexy-shell-config` is the same command for when `ssc` belongs to something
  else, such as Stata's `ssc`. There is no `ssc install`: it is rejected with a
  pointer to `ssc update`, and nothing runs.
- The familiar shortcuts stay: `tips`, `status`, `aliases`, `ec`, `zshconfig`,
  `reload`, `ssc-update`, `ssc-restore` and the rest, with the same arguments
  and exit codes.
- SSC no longer replaces a name that is already used. Its shortcuts are set up
  after your plugins and `~/.zshrc.local`, and only where no alias, function,
  Zsh builtin or keyword, or program in `PATH` has the name. Nothing is run to
  check. `tips`, the startup tip, `ssc help` and the installer then name the
  form that works, so their instructions stay usable. After installing a
  program with such a name, `reload` gives it its name.
  - With extras on and Oh My Zsh's own `d` function, `d` now stays Oh My Zsh's
    (directory list) instead of running Docker.
- `ssc_skip_shortcuts=(gp docs)` in `~/.zshrc.local` turns shortcuts off. An
  `unalias` (or `unalias -s`) there from earlier versions keeps working without
  errors; an `unalias` function of your own is left alone.
- The extras' suffix aliases (`.md`, `.json` and others open in your editor)
  follow the same rule: an existing suffix alias for that extension is kept.
- The startup tip, shown before plugins and `~/.zshrc.local` load, no longer
  suggests a shortcut whose name `~/.zshrc.local` uses, or that was taken when
  the last shell started.
- `source ~/.zshrc` starts from a clean state: SSC's own shortcuts are taken
  back first, so `~/.zshrc.local` can define a function with a shortcut's name,
  and removed opt-outs no longer linger.
- `ls` and `cd` remain SSC's on purpose (eza and zoxide).
- Setting up the shortcuts takes under 1 ms. On Ubuntu 24.04, the median
  interactive startup was 84.2 ms (before: 83.6 ms) in the same conditions,
  within the variation between runs.

### Colored prompt logo (#9)

- On Ubuntu and Debian (also in WSL and over SSH) the operating system logo
  at the start of the prompt has its distribution's color: orange for Ubuntu,
  red for Debian, readable on light and dark terminals. Other systems,
  including macOS, keep the monochrome logo, as does `NO_COLOR`.
- `logo color off` / `logo color on` (also `ssc logo color ...`) choose,
  apply at once and are kept across sessions and updates, and in SSC's
  backups. Colors set for the logo in `~/.p10k.zsh` always win. Fastfetch, `status` and `tips` are
  unchanged.
- The colors are one table (`_ssc_logo_pairs`); another distribution needs
  only an entry. Startup reads `/etc/os-release` with Zsh builtins only.

### Fixes

- The system overview (the greeting and `status`) fits the window on every
  platform, read again each time it shows: the full layout (the Mac's large
  logo) only in a spacious window of at least 120 columns and 30 rows, the
  compact lines with the system's small logo beside them when they fit, the
  logo above them in narrower windows, and the lines without a logo only as
  the last resort. Before, only the Mac's greeting adapted;
  Linux, WSL and PowerShell always used the full layout, which ran past
  narrow windows. Written to a file or a pipe, `status` keeps the full
  layout.
- Ctrl+C while APT runs through `sudo` on Ubuntu or Debian (also in WSL) now
  ends with "Canceled. Installed or updated packages may remain." and exit
  status 130, as documented, instead of an error about `apt-get`. sudo gives
  APT a terminal of its own, so only APT received the Ctrl+C. Nothing else
  changes: the installer had already stopped before changing the shell
  configuration.
- On a Mac, an interactive non-login shell whose `PATH` already starts with
  the native Homebrew, but whose environment does not name it or names an
  Intel Homebrew, uses the native Homebrew. Newer Homebrew versions print nothing from `brew shellenv` in that
  case, so `HOMEBREW_PREFIX` stayed empty (Powerlevel10k and the plugins did
  not load) or stayed `/usr/local`. SSC now sets the native Homebrew's
  variables and completion folder itself, with older and newer Homebrew.
- `logo color` says that the logo is monochrome while `NO_COLOR` is set,
  instead of calling it colored, and `logo color on` says it stays so.
- A wrong option to `ssc update` shows the usage of `ssc update`, not the
  installer's own list of options.
- Restore always ends by saying that SSC's own folders (`~/.local/share/ssc`
  and `~/SSC Backups`) stay, also when SSC installed nothing that is still
  there.

### Releases

- A draft release can be created by hand from an existing tag
  (`workflow_dispatch` with the tag), for a tag whose commit message
  contains `[skip ci]` and therefore started no workflow. It runs the same
  checks and never publishes the release.

## v1.0.0

The first stable release. It brings together the unreleased v0.1.13 to
v0.1.15 work.

### Installation on a new Mac

- **Zero prerequisites, one command.** A new Mac needs nothing but `curl` and
  an administrator account. Homebrew is installed from its official package,
  only after macOS accepts it as notarized and Homebrew's Developer ID
  (927JGANW46) signed it. The password is asked once and forgotten when the
  administrator steps end; Homebrew's updates, Python and SSC itself install
  without it. With Homebrew already installed, no password is needed. SSC adds
  Homebrew to the shell, so there are no PATH steps to follow.
- Apple's Command Line Tools are no longer needed. On a macOS 26.1 Mac, Apple's
  update service did not offer them at all and its search could hang for over
  20 minutes. Homebrew installs bottles and casks without them on Apple
  silicon, and Git and Python come from Homebrew. The `/usr/bin/git` stub,
  which only opens Apple's install dialog, is no longer taken for a working
  Git. The earlier approach is kept on the `variant/clt-bootstrap` branch.
- The Command Line Tools are optional and recommended for development. On a
  first interactive installation without them, SSC asks with its other
  questions and installs them right after Homebrew with the same password.
  It searches for up to two minutes and shows the download progress; S or
  Ctrl+C skips at any time, and five minutes without progress end the wait.
  After a technical failure, SSC can open Apple's installation window (it may
  appear behind the terminal) and continues without waiting. The step never
  stops SSC's installation. Without the tools, the installer ends with how to
  install them later, and `tips` shows their state.
- **Apple Silicon native, no Rosetta.** A terminal under Rosetta restarts the
  installer as ARM64, Intel Macs get a clear message, and only the Homebrew in
  `/opt/homebrew` is used, also by the shell. Unsupported Linux architectures
  are refused before any download. CI checks that the tools are ARM64 builds.
- If no Python 3.9+ works, the installer installs it with Homebrew on macOS,
  or offers to install it with APT on Ubuntu and Debian.
- APT installs no longer stop at a package's setup question: on a minimal
  Ubuntu, installing Python pulled in `tzdata`, which waited for a time zone.
  Each `apt-get install` runs with `DEBIAN_FRONTEND=noninteractive` for that
  command only; SSC changes no system setting or time zone.
- Quieter Homebrew through its official settings (`HOMEBREW_NO_ASK`,
  `HOMEBREW_NO_ENV_HINTS`, `HOMEBREW_NO_PATH_SHADOW_CHECK`,
  `HOMEBREW_NO_UPDATE_REPORT_NEW`): no "Do you want to proceed?" after the
  installer has already asked, and no hints about steps SSC has done.
  Download progress, package names, warnings and errors stay visible. SSC says
  that Homebrew's notes about adding plugin lines to `~/.zshrc` need no action.
- iTerm2's settings are read with macOS's `defaults` and `plutil`, so SSC also
  works with a Homebrew Python that cannot load its XML module (seen on macOS
  26.1). The default profile is read with `defaults`: `plutil` cannot print a
  single string as JSON, so SSC did not see it, the new profile did not
  inherit its colors, and a restore left the removed SSC profile as default.
- Apple Terminal fonts: SSC waits up to 10 seconds for macOS to register the
  just-installed MesloLGS NF instead of rolling the installation back.
- `curl … | bash` no longer crashes macOS's bash 3.2 (segmentation fault
  right at the start): `get.sh` no longer duplicates its own script input as
  the answer input when bash reads the script from stdin. The documented
  `bash -c "$(curl …)"` was not affected.

### Installer look and wording

- One consistent style: pink section headings, dim explanations above short
  questions, cyan commands, colored progress bars, red only for errors, and
  plain text without a terminal or with `NO_COLOR`. The installer, `tips`,
  the alias tables and the startup tip use the same pink, purple, cyan and
  amber in 256-color shades with about 4.5:1 contrast on white and on black
  (bold basic cyan and yellow turned bright and unreadable on light
  backgrounds); descriptions use the terminal's own text color. `NO_COLOR`
  now also turns off the colors of the system overview. Explanations and
  messages fit an 80-column window, and in a narrow window the progress line
  shortens the step name, never the "Press S" hint.
- Plainer questions and steps: "Use Nano as your default terminal editor?"
  (with what Yes and No change), iTerm2 as optional, Homebrew and the Command
  Line Tools explained by what they are for, "Nothing appears while you type
  it" for the password, and the steps "Setting up required tools" and
  "Setting up your shell".
- The end of an installation is short: "Installation complete" with the
  backup that was made (or that none was needed), the next step with
  `exec zsh -l` in the command color, and a few first commands. The full alias
  table stays in `tips` and `aliases`. An update shows the old and new
  version, the backup or that none was needed, and the next step. A restore
  says "Original shell configuration restored."
- While the Command Line Tools install, S says "Press S to stop waiting": it
  ends SSC's waiting, not Apple's installation. A search timeout is reported
  in minutes, and a failed download check says that SSC stopped before
  running anything from the downloaded archive. No more "Terminated: 15" line.

### Shell

- Clearer help texts: "Clear screen" for Ctrl+L, Ctrl+D "exits the shell",
  `gp` pushes to "your Git remote" (not only GitHub), the faded suggestion,
  and `myip` names the service it uses. `ssc-update --extras` and similar
  options end with "Type reload to load the change."
- `ec` and `zshconfig` open `~/.zshrc.local`, your own settings, instead of the
  managed `~/.zshrc`, which used to make later updates stop. The first time
  they create it, readable only by you.
- `ecx` shows the extras aliases read-only and explains how to change one.
- `ssc-restore` restores the shell from before SSC; the installer copy's
  `install.sh restore` still works from any terminal if the shell does not
  start.
- `status off` / `status on` choose whether the system overview shows when a
  terminal opens, independently of `tips off` / `tips on`.
- Below the startup tip: `More: tips · Disable: tips off · Clean terminal:
  Ctrl+L`. The tip has an empty line above it and no icon.
- `tips` lists the shell's real key bindings (Ctrl+W, Ctrl+U, Ctrl+Q, Ctrl+L,
  Ctrl+D) and opens in a pager when it is taller than the window ("Ctrl+X or q
  to close (Ctrl+X also closes Nano)"). `aliases` shows just the alias table.
- The Linux and WSL system overview shows only the system disk (and `/home`
  when it is its own partition). On WSL it used to list every Windows drive
  and read-only system mount, and the longest line was cut off. The layout is
  in `~/.config/fastfetch/linux.jsonc`, managed by SSC like the macOS one.
- `python` runs `python3` where there is no `python` command; a `python` of
  its own (virtual environment, pyenv, system) is left alone.
- `ls -ltr` and other options eza reads differently work again with eza 0.23
  and later.
- Everything is named after SSC: data in `~/.local/share/ssc`, Homebrew setup
  in `~/.ssc-brew.zsh`, and `_ssc_` functions. Installations of earlier test
  releases need a restore with their own installer and a fresh install.

### Documentation

- A shorter README for new users: the motto, the install command, four
  benefits, first things to try, compatibility, update and restore, safety and
  privacy, and a summary of the testing scope. The details moved to `docs/`:
  [Using SSC](docs/USAGE.md), [Installation, backups and recovery](docs/INSTALLATION.md),
  [How v1.0.0 was tested](docs/TESTING.md) and [Development](docs/DEVELOPMENT.md).
- More precise claims: no telemetry *of SSC's own* (installation downloads
  from third-party services), what checksums do and do not prove, that the
  Command Line Tools may still need administrator permission when Homebrew is
  installed, and which platforms were tested how.

### Removed

- The unsigned macOS disk image build and its helpers. The one-line `get.sh`
  installation replaces it.
- `--install-homebrew`, which ran Homebrew's install script. It is still
  accepted and ignored, so older commands keep working.

## v0.1.12

- `myip` is listed in `tips` and in the installer's alias table. It stays in
  the main configuration, keeps its output, works on macOS and Linux, and only
  contacts api.ipify.org when you run it.

## v0.1.11

### Aliases and extras

- `gp` is `git push` again. The old `gp` staged everything, committed with an
  empty message and pushed, which could publish files such as `.env`.
- `ipconfig` no longer replaces the macOS command of the same name.
- `browse` opens the default browser on macOS, Linux and WSL instead of
  Chrome. `o` also works on WSL. Both explain when nothing can open the file.
- `ls` (eza) falls back to the system `ls` for options eza does not know, so
  `ls -ltr` and `ls -lt` work.
- New `config/extras.zsh` with the narrower aliases: `ohmyzsh`, `softreload`,
  `d`, `dps`, `publicip`, `lg`, `neo`, `convhtml` (macOS), `ipconfig` (Linux)
  and the editor shortcuts for `.md`, `.json`, `.cs`, `.ts` and `.html` files.
  Off for new installations; `--extras` / `--no-extras` turn them on and off and
  the choice is remembered. The installer names extras aliases that the main
  configuration replaces. `~/.zshrc.local` now loads after all SSC aliases.
- Aliases for optional tools (Docker, LazyGit, Neowofetch, `dig`, Fastfetch on
  macOS) exist only when the tool is installed.

### tips

- `tips` shows the active aliases, keyboard shortcuts, zoxide navigation,
  configuration and update help, adapted to the terminal width. The installer
  shows the same alias table and points to `tips`.
- A short random tip appears below the greeting when a terminal opens. It only
  mentions features this computer has. `tips off` / `tips on` are remembered.

### Updates and backups

- `ssc-update` updates SSC from the latest release, keeps your choices, says
  when SSC is already current and prints the old and new version, the backup
  and how to go back. `ssc-update --extras` / `--no-extras` change extras.
- Backups go to `~/SSC Backups/<date>_<time>_<reason>/` with a README. Older
  `~/Dotfiles Backups` folders are left alone. If the backup fails, nothing
  changes. A failed update keeps the previous installer copy.
- Updating from older releases adds the new managed files.

### Platforms

- Ubuntu 24.04 and WSL get Fastfetch from its official GitHub `.deb`,
  pinned to 2.71.0 and verified by SHA-256, installed with APT.
- The greeting and tip only run in interactive shells.

## v0.1.10

- The installer logo is centered on the real terminal width on macOS. The
  width came from `tput cols` inside a command substitution, where macOS
  reports its 80-column default, so wide windows showed the logo on the left.

## v0.1.8

- The installer logo and version line are centered on the terminal width.
- iTerm2 gets a **Sexy Shell Config** profile with MesloLGS NF, so the icons
  work without changing fonts by hand. It is an iTerm2 Dynamic Profile that
  inherits everything else from your default profile. When iTerm2 is not
  running it becomes the default; when the installer runs inside iTerm2, the
  current tab switches to it. Restore removes it and brings back your
  previous default profile.
- After installing, the installer shows how to load SSC right away
  (`exec zsh -l`) and introduces the `reload` alias, highlighted like the
  alias table.
- The version line uses the terminal's own dimmed text color, so it stays
  readable on the light variant of Apple Terminal's default Basic profile.
  The last rows of the gradient are darker for the same reason.

## v0.1.7

### Install with curl instead of a disk image

- New `get.sh`, published with each release:
  `bash -c "$(curl -fsSL https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh)"`.
  It pins the release version and the SHA-256 of its archive, verifies the
  download, keeps the installer in `~/.local/share/hype-dotfiles/installer` for
  later restores, and offers install/update or restore. It also works as
  `curl … | bash`, reading answers from the terminal.
- Files downloaded with curl are not quarantined, so macOS Gatekeeper no longer
  asks for approval. The unsigned disk image required two approvals in System
  Settings and could be blocked by Chrome, so it is no longer published. The
  build script stays for a future signed and notarized release.
- iTerm2 is offered only when it is missing and the installer is not running
  in it (`TERM_PROGRAM`, `LC_TERMINAL`, the Applications folders and Spotlight).
  The default answer is no.
- The installer opens with a colored Sexy Shell Config logo and the version,
  with an ASCII fallback for narrow or non-UTF-8 terminals.
- Apple Terminal profile fonts are changed only when the installer runs in
  Apple Terminal. Elsewhere, the new `--fonts` option installs MesloLGS NF for
  your account without touching Terminal.

### Disk image hardening (kept for a future signed build)

- One launcher with an install/restore menu, no executable files in the
  payload, the Terminal font script passed to `osascript` as text, and a
  quarantine check in CI.

### Fastfetch greeting

- Added `tests/startup_check.py`, which runs in CI on macOS and Linux and
  checks the greeting in real login shells with Powerlevel10k's instant prompt,
  after `reload`, through `status`, in compact mode, and stays quiet in
  non-interactive shells. The fix itself shipped in v0.1.6 and was confirmed
  on a Mac.

### Release and privacy

- Added a privacy test for personal home paths, private addresses, local
  hostnames, private keys, and unexpected e-mail addresses. It also runs on the
  extracted release archive.
- The release workflow verifies that the archive rebuilds byte for byte.

## v0.1.6

- Fastfetch runs before Powerlevel10k's instant prompt. The instant prompt
  redirects stdout while Zsh starts, so from the second shell onward, once its
  cache existed, the TTY check failed and the greeting was skipped.

## v0.1.5

- Both disk image launchers call the Python installer directly instead of the
  nested `install.sh`.

## v0.1.4

- Roll back shell and Terminal changes on cancellation.

## v0.1.3

- Renamed to Sexy Shell Config and simplified the macOS disk image.

## v0.1.2

- Stabilized the disk image mount check on CI.

## v0.1.1

- Compact Fastfetch status on Ubuntu and WSL.

## v0.1.0

- First release: portable Zsh configuration and installer.
