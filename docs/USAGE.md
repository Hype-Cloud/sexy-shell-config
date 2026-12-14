# Using SSC

[← Back to the README](../README.md)

## Help in the terminal

Type **`tips`** at any time. It lists the aliases, keyboard shortcuts and
settings that work on your computer. In a short window it opens in a pager:
Ctrl+X or q closes it. `aliases` shows just the alias table.

| Command | What it does |
| --- | --- |
| `tips` | Help: aliases, shortcuts, navigation, settings |
| `aliases` | All aliases in one list |
| `ec` | Edit your personal shell settings (`~/.zshrc.local`) |
| `ecx` | View optional shortcuts (read-only) |
| `reload` | Restart Zsh, for example after a change |
| `o` / `browse` | Open a file, folder or URL / open it in your browser |
| `docs` | Go to Documents |
| `myip` | Your local and public IP address (uses api.ipify.org) |
| `gp` | Push commits to your Git remote (`git push`) |
| `status` | Show the system overview again |
| `upgrade` | Update and clean up Homebrew packages (macOS) |
| `ssc-update` | Update SSC to the latest release |
| `ssc-restore` | Restore your original shell configuration |
| `ssc help` | Every SSC command, with the shortcut that works in this shell |
| `ssc shell speed [on\|off]` | How long this shell's SSC configuration took to load (Zsh: `~/.zshrc`; PowerShell: SSC's profile, see below). `on` shows it once before the first prompt of each new interactive shell; `off` (the default) stops it. |
| `ssc help COMMAND` | Help for one command: its forms and what they do (also `ssc COMMAND help` or `--help`, and `tips help`, `reload help`... for SSC's own shortcuts). It only shows text. |

### SSC commands

Every SSC command also has a long form under one name, `ssc`, which keeps
working when a shortcut's name is taken:

| Command | Shortcut |
| --- | --- |
| `ssc tips` / `ssc tips on` / `ssc tips off` | `tips` |
| `ssc status` / `ssc status on` / `ssc status off` | `status` |
| `ssc logo color` / `ssc logo color on` / `ssc logo color off` | `logo` |
| `ssc logo background` / `ssc logo background on` / `ssc logo background off` (Zsh) | `logo` |
| `ssc aliases` | `aliases` |
| `ssc edit` | `ec`, `zshconfig` |
| `ssc reload` | `reload` |
| `ssc update` (with `--extras`, `--no-extras` and the other options) | `ssc-update` |
| `ssc restore` | `ssc-restore` |
| `ssc touch-id` / `ssc touch-id on` / `ssc touch-id off` (macOS) | |
| `ssc vscode` / `ssc vscode on` / `ssc vscode off` | |
| `ssc help` | |

`sexy-shell-config` is the same command under its full name, for when `ssc`
belongs to something else (for example Stata's `ssc`). SSC has no
`ssc install` command and never will; for SSC itself, use `ssc update`.

### Your names first

SSC never takes a name that is already used. When it starts, after your
plugins and `~/.zshrc.local`, it defines each shortcut only where nothing else
has the name: no alias, function, Zsh builtin or keyword, and no program in
your `PATH`. It only looks the names up; nothing is run. Where a name is
taken, the other command keeps it and the `ssc` form still works. `ssc help`,
`tips` and the startup tip name what works in your shell.

- `ls` and `cd` are the two exceptions: SSC replaces them on purpose, with
  eza and zoxide.
- To turn a shortcut off, list it in `~/.zshrc.local`:
  `ssc_skip_shortcuts=(gp docs)`. An `unalias gp` there, from earlier
  versions, still works the same way.
- Names are checked when the shell starts. After installing a program whose
  name an SSC shortcut uses, type `reload` (or `ssc reload`) to let the
  program have it. If `ssc` and `sexy-shell-config` are both taken, the
  commands still work as `_ssc_command`, for example `_ssc_command restore`.

### Startup screen

When a terminal opens, SSC shows the system overview (Fastfetch) and one
short startup tip. `status off` / `status on` and `tips off` / `tips on` turn
them off and on, independently. Your choice is kept across sessions and
updates. `status` shows the overview at any time, and Ctrl+L clears the screen.

The overview fits the window, on every platform. The full layout (on a Mac
with the large logo) shows only in a spacious window, about a maximized one:
120 columns and 30 rows. Smaller windows get the compact lines with your
system's small logo beside them; where they do not fit side by side, the
logo goes above the lines, and only when even that does not fit do the lines
show without a logo. How wide the lines are is estimated from your CPU's
name, without starting any program. Windows keeps its small logo in the full
layout too, so it stays balanced with the information block. The size is
read each time, so `status` after you resize the window fits the new size.
Written to a file or
a pipe (`status --format json > file`), `status` shows the full layout.

### Prompt logo

On Ubuntu and Debian (also in WSL and over SSH) the operating system logo at
the start of the prompt has its distribution's color: orange for Ubuntu, red
for Debian, readable on light and dark terminals. Other systems, including
macOS, keep the monochrome logo, as does `NO_COLOR`. `logo color off` keeps it
monochrome everywhere and `logo color on` brings the color back; both apply
at once and are kept across sessions and updates. Colors you set yourself for
the logo in `~/.p10k.zsh` (`POWERLEVEL9K_OS_ICON_FOREGROUND` and
`_BACKGROUND`) always win. The Fastfetch overview does not change.

In Zsh, `ssc logo background off` puts the distribution-colored glyph on a
neutral segment; `ssc logo background on` restores the existing colored
segment (the default). `ssc logo background` reports that preference.
Ubuntu uses orange on near-black and Debian red on white, each above 4.5:1
contrast in the standard xterm palette. Custom terminal palettes and fonts
still need visual review. `logo color off` and `NO_COLOR` take precedence;
turning color back on restores your selected background style. Personal
Powerlevel10k colors and separators stay yours. This preference is Zsh-only.


### Update notices

When a newer SSC release is out, the startup screen of Zsh and of PowerShell 7
(new in v1.2.0 for PowerShell, #94) shows one more line below the tip, with
the commands that act on it:

```text
↑ SSC v1.3.0 is available
   Update: ssc update · Skip this version: ssc update dismiss · Turn off: ssc update notify off
```

| Command | What it does |
| --- | --- |
| `ssc update` | Update, as always: SSC never updates itself. |
| `ssc update check` | Ask GitHub now and say whether a newer release exists. Works with notices off. |
| `ssc update dismiss` | Stop showing the notice for this release. A newer release shows again. |
| `ssc update notify off` / `on` | Stop or restart the daily check and its notice. Off stops the requests themselves, not just the notice. |

- Notices are on by default and need no setup. The setting and a dismissed
  release are kept across sessions, `reload` and updates, independently of
  `tips` and `status`.
- **How the check works:** at most once a day, an interactive shell on a
  terminal opens GitHub's address for SSC's latest release in the background.
  It sends nothing about you or this computer, waits for nothing at startup
  and never prints over your prompt. The answer, a version number, is saved in
  `~/.local/share/ssc/updates` (private to you); the next terminal shows the
  notice from it. Drafts and pre-releases are never offered.
- Failures stay quiet: offline, GitHub limiting requests or an unexpected
  answer only delay the next check (48 hours, then 96, then a week until one
  succeeds). `ssc update check` says what went wrong.
- `ssc update notify off` takes effect at once: no check starts after it,
  including one a terminal had just scheduled. A request already under way
  (it takes at most 10 seconds) still finishes and saves its answer, which no
  notice shows while notices are off.
- `ssc update dismiss` skips the release that this terminal's notice showed,
  even if a check has found a newer one since.
- SSC reads and writes `~/.local/share/ssc/updates` only while it is a real
  folder (not a link) of yours that nobody else can change, and never writes
  through a link or into a folder inside it. A damaged file there is ignored
  and replaced by the next check.
- Scripts, non-interactive shells (including `ssh HOST COMMAND`), interactive
  SSH sessions and installations from a folder (with `./install.sh`, which
  have no release version) never check by themselves and never show a
  notice. `ssc update check` works everywhere.
- **PowerShell 7** shows the same notice and offers the same commands. On
  macOS and Linux it shares `~/.local/share/ssc/updates` with Zsh, so a
  dismissed release or `notify off` applies to both. On Windows the folder is
  `%LOCALAPPDATA%\Sexy Shell Config\updates`, separate from Zsh in WSL, and
  a release is offered only if it has the Windows installer (`get.ps1`): the
  check then also asks GitHub whether that file exists, without downloading
  it. The check runs in a separate, windowless PowerShell process that
  startup does not wait for. `get.ps1 -Restore` removes the Windows folder
  with the profile.

### Touch ID for sudo (macOS)

New in v1.2.0; v1.1.0 has no `ssc touch-id`.

`ssc touch-id on` lets `sudo` accept your fingerprint instead of your
password. It is off unless you turn it on (the installer offers it once, see
[Installation](INSTALLATION.md#touch-id-for-sudo-mac)), and it changes a
system setting for every account on the Mac, so `sudo` asks for your password
once to make the change.

- SSC adds Apple's own line (`auth sufficient pam_tid.so`, the one in
  `/etc/pam.d/sudo_local.template`) to `/etc/pam.d/sudo_local`, which macOS 14
  Sonoma and later keep across system updates. It never changes
  `/etc/pam.d/sudo`, other PAM files or other lines, installs no other module
  and does not change who may use `sudo` or for how long.
- Your password keeps working. Where Touch ID cannot be used (over SSH, with
  the lid closed, inside tmux or screen, or when no finger is enrolled), `sudo`
  asks for the password as before. SSC does not promise Touch ID there.
- An existing `sudo_local` keeps its lines, owner and permissions; SSC adds
  its marked line at the end. Before each change, on or off, SSC saves the
  current file in `~/SSC Backups`. If any step before the change fails, or
  `sudo_local` changes while SSC waits for your password, nothing is written;
  if the result cannot be confirmed, SSC says what the file holds now.
  If Touch ID for sudo is already on (your own line), SSC leaves it alone. On
  macOS 13 or when `sudo_local` is not a plain file, SSC changes nothing and
  says why.
- `ssc touch-id off` removes only SSC's line, and the file only when it is
  still exactly the one SSC created. `ssc touch-id` shows whether it is on.
- `ssc restore` does not change it: it says that Touch ID for sudo stays on
  and shows the command that turns it off,
  `sh ~/.local/share/ssc/installer/touch_id.sh off`.

### PowerShell 7

If you set up PowerShell 7 with SSC (see
[Installation](INSTALLATION.md#powershell-7-macos-and-linux)), `pwsh` gets
SSC's prompt, the shortcuts `ll`, `la`, `l`, `o` and `docs`, zoxide's `z`,
fzf's Ctrl+R (with the PSFzf module) and, on a plain start, the system
overview and one short startup tip, as in Zsh. Each part is used only when its tool is installed, and a shortcut only
where its name is free; starting PowerShell downloads nothing.

- `status off` and `logo color off` work in PowerShell too, and are shared
  with SSC's Zsh on the same computer.
- The startup tip names only what works in this PowerShell: the commands
  and shortcuts it can use, your own key bindings, the tools installed. Its
  last line says where to see more (`tips`) and how to turn it off. `tips
  off` / `tips on` (or `ssc tips off|on`) are PowerShell's own setting,
  separate from Zsh's, and kept across updates. With `NO_COLOR` set, the
  tip, `ssc tips` and `ssc help` have no colors.
- Your own settings go in `~/.local/share/ssc/powershell/profile.local.ps1`.
  It loads before SSC's shortcuts, so your definitions win; to skip some of
  SSC's shortcuts, set `$SscSkipShortcuts = @('ll', 'o')` there. A short
  shortcut name yields to commands, programs and the modules your profile
  imports; to keep a name for a module that is only installed (it would
  load on first use), import it in `profile.local.ps1` or skip the name.
  SSC does not search all installed modules at startup: on Windows that
  took about 0.7 s.
- `ssc update --no-powershell` or `ssc restore` takes SSC out of PowerShell
  again.
- The prompt starts with **PS**, in letters, so you can tell PowerShell from
  Zsh at a glance, also without colors. A `prompt` function of your own in
  `profile.local.ps1` (or after SSC's block in your profile) still wins.
- The folder in the prompt shows only where its path starts (`~` for your
  home folder, or the drive) and its last part, for example `~`,
  `~\…\my-project` or `C:\…\System32`, so the prompt stays short in narrow
  windows. `pwd` shows the full path.
- `ssc help` lists the commands that work in this PowerShell, and `ssc tips`
  (or `tips`) the shortcuts and keys that work here: what your own commands
  already use, or what a missing tool would need, is left out. Most `ssc`
  commands are the same as in Zsh: `status`, `logo color`, `aliases`,
  `edit` (opens `profile.local.ps1`), `update`, `restore` and, on a Mac,
  `touch-id`. `ssc update check`, `dismiss` and `notify` belong to Zsh's
  update notice and stay there.
- `ssc reload` (or `reload`) loads SSC's settings again **in the same
  PowerShell**: your history, variables and the commands you defined stay,
  and your main profile does not run again. `profile.local.ps1` does, and the
  functions and aliases it defines are kept; a variable you set there needs
  `$global:` to survive a reload. It also finds programs installed since this PowerShell
  started, such as Fastfetch after `ssc update` in the same window: it looks
  through PATH again and, on Windows, adds the saved user and machine PATH
  entries this window lacks after its own (nothing is removed or saved).
  Starting a PowerShell does none of this, so startup stays as fast.
- As in Zsh, `ec` opens `profile.local.ps1`, `myip` shows your local IPv4
  addresses and asks api.ipify.org for your public one (only when you run
  it, within 5 seconds; it says so when that lookup fails), and
  `sexy-shell-config` is the full name of `ssc` where `ssc` is taken.
  `gp` stays PowerShell's own `Get-ItemProperty`; remove that alias in
  `profile.local.ps1` if you want SSC's `gp` (`git push`).
- `ssc tips` reads PSReadLine's key bindings when you ask: a key you
  remapped shows as you bound it, and one that is not bound is left out. It
  also has a few PowerShell examples (`Get-Help`, `Get-Command`, a pipeline).
- On Windows, `admin` opens PowerShell 7 as administrator in a **new
  window**, in the current folder (your home folder for a network drive);
  Windows asks first, and `exit` closes it. The PowerShell you typed it in
  stays as it was. The prompt shows **ADMIN** in an elevated PowerShell (in
  color and without). `ssc tips` there lists a few commands that need an
  administrator PowerShell (`sfc`, `DISM`); SSC never runs them or elevates
  by itself.
- **Terminal (Admin)** in the Win+X menu opens Windows Terminal's default
  profile as administrator: Zsh, when an SSC Zsh profile is the default.
  Windows Terminal cannot give elevated windows a default of their own yet
  (microsoft/terminal#13284), and SSC does not change the Win+X menu. Use
  `admin` in PowerShell 7 for an elevated PowerShell 7.

#### Switching between Zsh and PowerShell 7 (macOS, Linux)

`ssc shell pwsh` switches the current tab from Zsh to PowerShell 7, and
`ssc shell zsh` switches back **to the same Zsh**, with its history and
folder. It works from either side and never stacks shells: switching back and
forth ten times leaves one shell, not twenty. SSC goes back only to a shell it
started the other one from. If you typed `pwsh` or `zsh` yourself, those keep
their usual meaning, and SSC tells you to type `exit` to go back.

#### Choosing the shell for new tabs (Apple Terminal)

| Command | What it does |
| --- | --- |
| `ssc default-shell` | Show which shell new tabs open, and your account's login shell. |
| `ssc default-shell pwsh` | New Apple Terminal tabs and windows open PowerShell 7. |
| `ssc default-shell zsh` | New tabs open Zsh. |
| `ssc default-shell restore` | Back to the setting from before SSC changed it (`--original` is the same here: Apple Terminal keeps only that one). |

- It changes Apple Terminal's **Settings > General > Shells open with**, for
  your user only. Tabs that are already open stay as they are. Installing or
  updating SSC never changes it.
- `restore` goes back to what you had before SSC's first change, but only if
  the setting is still the one SSC wrote: if you changed it yourself since,
  SSC leaves your choice alone.
- In iTerm2 and other terminals SSC changes nothing and says where the
  setting is (in iTerm2: Settings > Profiles > General > Command).
- `--login` changes your account's login shell instead (with `chsh`, which
  may ask for your password), only for a shell listed in `/etc/shells`, and
  `ssc default-shell restore --login` changes it back. On a Mac, Homebrew's
  `pwsh` is not in `/etc/shells`; SSC does not edit that file, so use the
  terminal setting for PowerShell.

Explicit Windows `ssc shell zsh` and `--list` validate only initialized WSL2
registrations. Verification may start a stopped initialized distro, runs as its
ordinary non-root default user and has a time limit. SSC checks supported
Ubuntu/Debian and actual managed configuration/state, including custom XDG
data paths. It does not start OOBE to discover a target. A timeout is a failed
verification, not permission to switch to a different explicit/saved target.

#### Choosing the Windows Terminal default from WSL

In SSC Zsh under WSL, `ssc default-shell [show|pwsh|zsh [distribution]|DISTRIBUTION|restore [--original]]`
(`ssc default-shell Debian` is short for `ssc default-shell zsh Debian`, also in
native PowerShell)
uses native Windows interop and the current Windows account's installed,
checksum-verified recovery installer. It changes the same Terminal setting as
the native PowerShell command. Linux PowerShell is unnecessary. The action
makes no automatic downloads and does not load a Windows user profile. With
interop disabled or no matching local recovery copy, run the command in native
SSC PowerShell; repair the recovery copy there if needed. `--login` remains a
separate explicit change to the Linux account's login shell.

This route currently inherits the native installer's eligible-profile list;
independently installed WSL targets without a verified matching fragment still
need the discovery work tracked in #94. Choosing a Terminal default does not
change WSL's default distro or the `ssc shell zsh` preference.

#### SSC commands in PowerShell 7 on Windows

| Command | What it does |
|---|---|
| `ssc update` | Updates SSC where it is set up (#94): PowerShell 7 (the latest release's `get.ps1` for the PowerShell 7 part) and each WSL distribution with SSC's Zsh (that distribution's own `ssc update`, with its questions, in this window). With more than one, it lists them and asks which: Enter for all, numbers such as `1 3`, or `c` to cancel; with only PowerShell, it asks nothing. Finding the distributions can start a stopped one; one without its Linux account, or without SSC, is never touched: an update never installs SSC anywhere new. Each is updated on its own, PowerShell last, and a summary says which finished. In a script, `ssc update` updates only this PowerShell. |
| `ssc update --all` / `--current` / `--wsl NAME` | Without asking: every environment, only this PowerShell, or only SSC's Zsh in that distribution (exact name). |
| `ssc restore` | After a yes (`[Y/n]`: Enter is yes when you type it; n cancels), runs `get.ps1 -Restore -PowerShell` of the installed release. Only SSC's PowerShell 7 changes go; WSL, Zsh, the fonts, `profile.local.ps1` and the rest of your profile stay. |
| `ssc restore --all` / `--offline` | `--all`, after an explicit yes (`[y/N]`: Enter cancels), runs `get.ps1 -Restore`: everything SSC changed on Windows (also its Terminal profiles, the default profile and the fonts); it asks before removing a WSL distribution SSC installed. `--offline` runs only SSC's checksum-verified local copy of the installed release's `get.ps1` and never downloads: a missing or changed copy stops with nothing changed. Without it, that copy is still used first, and only when it is missing or changed is the same release downloaded and verified. Other options are refused. In Zsh, `ssc restore --offline` is accepted and changes nothing, since restore there is always local. Without SSC: the command in `%LOCALAPPDATA%\Sexy Shell Config\installer\RECOVERY.txt`. |
| `ssc default-shell [pwsh\|zsh [distribution]\|restore [--original]]` | Shows or chooses which of SSC's Windows Terminal profiles new tabs open (`get.ps1 -DefaultShell`). Only Windows Terminal's `defaultProfile` changes, after a backup. `restore` undoes SSC's most recent change of it (after PowerShell 7, then Ubuntu, then Debian, it goes back to Ubuntu); once more says there is nothing more to undo. `restore --original` sets back the one from before SSC. Neither changes a default you chose yourself since. `ssc default shell ...` is the same command. Without a working SSC profile: the default-profile commands in `RECOVERY.txt` (see INSTALLATION.md). Profiles are found by their GUID and SSC's record, not their names: a name you gave a profile in Terminal is shown, and one you hid or gave another command line is reported and not chosen. `zsh` also checks WSL distributions where SSC is installed without SSC's Terminal profile, and adds that profile only if you say yes. |
| `ssc shell speed [on\|off]` | PowerShell 7: how long this PowerShell took to start, measured while its profile loaded (SSC's profile, and since the process started; a reload shows only the profile). `on` shows that line at each new interactive PowerShell, `off` (the default) stops it. Nothing is measured again or written at startup. SSC's own Windows Terminal profile starts pwsh with `-NoProfileLoadTime` (PowerShell 7.3+), so PowerShell's own "Loading personal and system profiles took" line does not appear there; other ways of starting pwsh may still show it. |
| `ssc explorer [show\|on\|off]`, `ssc explorer noexit on\|off` | Windows: Explorer's **Run with PowerShell 7** for `.ps1` files (right-click; on Windows 11 under *Show more options*), which the PowerShell 7 setup adds for your account. It runs the script with `-File` (execution policy and downloaded-script checks apply) and keeps the window open afterwards unless `noexit off`. `off` removes it and keeps it off for later updates. |
| `ssc shell paste [on\|off]` | Pasting several lines (#110): Windows Terminal sends a paste as typed keys, and stock PowerShell runs each complete line at its Enter, with a new prompt each time (PSReadLine has no bracketed paste, PowerShell/PSReadLine#1471). With `on` (the default on Windows) SSC's Enter adds a line while more pasted keys are already waiting, so the block stays one input that runs once, at the last Enter (or yours, when the text did not end with a new line). It reads PSReadLine's own queue of keys read ahead; where a PSReadLine version has none, Enter works as stock. Only while Enter is still PSReadLine's `AcceptLine`: a binding of your own stays. SSC binds it at the first idle moment after the prompt appears, not during startup. `off` keeps PowerShell's own behavior. Verified in a real Windows console on the hosted runner (PSReadLine 2.4.5), not yet in Windows Terminal on hardware. |
| `ssc shell zsh [distribution]` | Opens SSC's Zsh in that WSL distribution in this tab, after checking SSC is set up there. `exit` comes back to PowerShell. |
| `ssc shell zsh` | Without a name: the distribution chosen with `--default`, else WSL's default distribution when SSC's Zsh is set up there, else a choice among those that have it (in a script it stops and names them). A named or chosen distribution that does not work is reported, never replaced by another. |
| `ssc shell zsh --list` | The registered distributions, which one is WSL's default and which one `ssc shell zsh` opens, and where SSC's Zsh is set up (checking can start a stopped distribution). |
| `ssc shell zsh --default [distribution]` / `--reset-default` | Shows or chooses the distribution `ssc shell zsh` opens, or goes back to WSL's default. Only SSC's own choice changes: WSL's default, Windows Terminal and login shells stay. |
| `zsh`, `ssc zsh` | The same as `ssc shell zsh`, without a name. When no distribution was chosen with `--default`, an SSC Zsh profile that new Windows Terminal tabs open comes before WSL's default. |
| `debian`, `ubuntu`, `NAME` / `ssc debian`, `ssc NAME` | The same as `ssc shell zsh NAME`, for each WSL2 distribution registered under that name. The bare name is defined only where no command, alias or function has it already (`ps` stays PowerShell's); `ssc NAME` always works. |
| `pwsh` / `ssc pwsh` in SSC's Zsh in WSL | Back to the PowerShell this Zsh was opened from (`exit` does the same); otherwise PowerShell 7 on Windows (`pwsh.exe`) in this tab, unless you chose `local` below. A `pwsh` installed in the distribution keeps the bare name `pwsh`; `ssc pwsh` still follows the choice. `ssc NAME` there opens another distribution's Zsh. |
| `ssc pwsh win` / `ssc pwsh local` in WSL | This time PowerShell 7 on Windows (`pwsh.exe`), or the `pwsh` installed in this distribution. `local` is never a silent fallback: without a local `pwsh` it says so and opens nothing. |
| `ssc pwsh --default [win\|local]` / `--reset-default` in WSL | Shows or chooses which PowerShell 7 `pwsh` and `ssc pwsh` open from this distribution (saved in its own SSC data; Windows' unless you chose `local`). Shortcuts where the names are free: `pwshl`, `pwshdl`, `pwshrd`. |

Each command downloads that release's `get.ps1` from GitHub over HTTPS (the
file the install command runs) and runs it only if it matches the release's
`SHA256SUMS`.

### Everyday shortcuts

- **Ctrl+R** searches your command history (fzf). Type a few letters, then
  press Enter.
- **`cd my-app`** jumps to a folder you visited before, from anywhere
  (zoxide). It only knows folders you have already visited; `zi` picks one of
  your recent folders from a list.
- **→** accepts the faded suggestion from your command history.
- **Esc Esc** adds `sudo` to the start of the command.
- **Ctrl+D** on an empty line exits the shell; **Ctrl+C** stops a running
  command.


## Your personal settings

Type `ec` to open `~/.zshrc.local`, your personal settings file. SSC loads it
last and never changes it, so your aliases and settings survive every update.
The first time, `ec` creates it so that only you can read it. Keep passwords
and API keys in your keychain or password manager, not in shell files.

When the same name exists in several places, `~/.zshrc.local` wins over
[your imported aliases](#your-aliases-from-before-ssc), which win over plugins
and SSC's shortcuts; SSC's main shortcuts win over extras (see
[Your names first](#your-names-first)). Aliases may use each other across
these files, for example `alias e=ec` in `~/.zshrc.local`.

## Your aliases from before SSC

If the `~/.zshrc` that SSC replaces has aliases, the first installation asks
whether to keep them, in one question. Yes (the default) copies them into
`~/.ssc-imported-aliases.zsh`, which SSC loads after its shortcuts and plugins
and before `~/.zshrc.local`. The question names, without their values, the
aliases whose name SSC or its plugins also use; yours win, unless you answer
`s`, which keeps SSC's and leaves yours in the file, turned off. On a first
installation, Oh My Zsh is downloaded after the question, so it names only
conflicts with SSC's own shortcuts; your aliases win over plugin aliases
either way. There is no question when there is nothing to import.

- **What is imported:** plain `alias NAME=VALUE` lines, each on its own line
  outside any condition or function, with a fixed value. The value means
  exactly what it meant before; SSC writes it in single quotes.
- **What is skipped:** aliases inside `if`, functions or other blocks, on a
  line with other commands, over several lines, with a computed value (`$`,
  backticks, `*`, `~`, and `^`, `#` or `''` that Zsh options can change),
  global and suffix aliases, and aliases that the file changes or removes
  later, including with `unalias -a`, `unalias -m PATTERN`, `unhash -a`,
  `disable -a`, `eval` or a computed name. The file lists them by line number, without their
  values. SSC never imports functions, variables, `PATH`, plugins or other
  settings, and does not follow files that your `.zshrc` loads.
- **After an `eval`:** SSC cannot know what an `eval` line does without running
  it, so no alias defined above it is imported, even a common one such as
  `eval "$(zoxide init zsh)"`. The file names that line for each such alias;
  copy the ones you want into `~/.zshrc.local`.
- **Nothing runs:** SSC reads the old configuration as text. It never sources
  or runs it.
- The file is yours: SSC never changes it again. Edit it, or delete it to
  stop using these aliases. Aliases that are also in `~/.zshrc.local` are in
  it, turned off, since `~/.zshrc.local` wins. A function defined as `NAME()`
  in `~/.zshrc.local` wins over an alias of that name, too.
- SSC loads the file only while it is a plain file (not a link) that belongs
  to you and that nobody else can change. If a file of that name already
  exists, the installer leaves it as it is and says whether it is loaded.
- Without a terminal (for example in a script), nothing is imported; the
  installer says how many aliases it found and how to import them. Later, or
  after answering No: `ssc update --import-aliases` (or `ssc-update
  --import-aliases`, or `sexy-shell-config update --import-aliases`; the hint
  names one that is SSC's on this computer, else the installer's full path). It reads your configuration from before SSC, which SSC
  keeps in `~/.local/share/ssc/original/zshrc`. `--no-import-aliases` answers
  No without asking. Neither the question nor the hint comes again.
- Restore removes the file only if it is exactly as SSC wrote it; your edits
  stay. Your original `~/.zshrc`, which comes back, has your aliases anyway.

## Extras

Extras are more aliases for Docker, LazyGit, `dig` and a few narrower tasks
([`config/extras.zsh`](../config/extras.zsh)). They are off for new
installations. `ecx` shows them read-only. Turn them on with
`ssc-update --extras` and off with `ssc-update --no-extras`; SSC remembers the
choice. Aliases for optional tools appear only when the tool is installed.

## Editor

The installer asks **Use Nano as your default terminal editor?** (default:
Yes). With Yes, Nano is used in interactive Zsh, for Git commits and rebases, for
`sudoedit` and in SSC's editor shortcuts. With No, your current editor
preferences stay. The setting is called *Force Nano*; change it later with
`ssc-update --no-force-nano` (and back with `ssc-update --force-nano`), then
type `reload`.

With Nano off, you can choose another editor in `~/.zshrc.local`:

```zsh
export EDITOR=vim
export VISUAL=vim
```

In this mode Git keeps its own `core.editor` and `sequence.editor`, and
`sudoedit` respects `SUDO_EDITOR`.

## Fonts and terminals

For the icons, the terminal app needs the **MesloLGS NF** font.

- **Apple Terminal:** SSC sets MesloLGS NF in Terminal's default and startup
  profiles. macOS asks once whether Terminal may control Terminal
  (Automation). If you decline, the installer stops before it changes your
  shell configuration; the tools and fonts it already installed stay. Allow
  Terminal under **System Settings → Privacy & Security → Automation**, or run
  the installer from another terminal app such as iTerm2, and run it again.
- **iTerm2:** SSC adds a **Sexy Shell Config** profile with MesloLGS NF that
  inherits everything else from your default profile. If iTerm2 is not running
  during the installation, it becomes the default profile; otherwise choose
  **Settings → Profiles → Other Actions → Set as Default**. Restore brings your
  previous default back.
- **Windows Terminal (WSL):** install the four `.ttf` files from
  [`fonts/meslo/`](../fonts/meslo/) in Windows (right-click → Install), then
  open **Settings → Profiles → Ubuntu (or Debian) → Appearance → Font face**
  and select **MesloLGS NF**. Open a new tab with that profile.
- **VS Code's integrated terminal** (also the PowerShell extension's
  console): `ssc vscode on` adds
  `"terminal.integrated.fontFamily": "MesloLGS NF"` to VS Code's user
  `settings.json`, then open a new terminal there. SSC never asks about it
  during installation and does nothing at shell startup. It changes only that
  one line, and only where no font is set: a font of your own stays, a Nerd
  Font you use already is fine as it is, and a file SSC cannot read safely
  (the key twice, say) is left alone. The font must be installed on that
  computer (on Windows, by SSC's PowerShell 7 setup). `ssc vscode` shows the
  font in use; `ssc vscode off` and a full restore (`ssc restore` on macOS
  and Linux, `ssc restore --all` on Windows) take SSC's line out while it is
  still what SSC wrote, giving back the file's exact bytes when nothing else
  changed. With Remote - WSL or SSH, the VS Code on your desktop draws the
  terminal, so run `ssc vscode` there (in WSL it only says so). Stable VS
  Code only, its default profile; elsewhere (Insiders, VSCodium, another
  profile): **Settings**, search *terminal font family*, enter
  `MesloLGS NF`.
- **Other terminals and SSH:** install the fonts on the computer that runs the
  terminal app and select **MesloLGS NF** in its profile.

## Privacy

SSC collects no telemetry of its own. Installation downloads software from
third-party services (GitHub, Homebrew, Apple and your Linux distribution's
package servers). The optional `myip` command contacts api.ipify.org when you
run it. Screenshots of the system overview can show your username and
computer name.

Update notices are the only requests SSC makes by itself: at most once a day,
a request to github.com for the address of SSC's latest release
([details](#update-notices)). It carries no SSC identifier, installed
version, system or architecture information and no curl settings of yours;
like any web request, it shows GitHub your IP address and that curl made it
(in PowerShell, .NET; on Windows, a second request asks whether the
release has `get.ps1`). `ssc update notify off` stops it.
# PowerShell logo background

In PowerShell, `ssc logo background on` selects a colored logo segment;
`ssc logo background off` selects a colored glyph on a neutral background
(the default). `ssc logo background` reports the preference. It persists
independently of `ssc logo color on|off`; NO_COLOR takes precedence.
The separate PS label always keeps its neutral gray background.
`ssc logo label off` hides that PS label for a cleaner prompt (PowerShell
only; it tells PowerShell from Zsh, so it is shown by default), and
`ssc logo label on` shows it again; `ssc logo label` reports it. The choice
is kept across sessions and updates and applies to the next prompt.
