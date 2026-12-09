# Testing a pre-release

Public beta publication remains blocked under #72. For the unpublished
integration build, use [TEST_CANDIDATE.md](TEST_CANDIDATE.md): setup choices,
Ubuntu/Debian first run, UEFI continuation, Windows offline restore/default
shell, Preview/stale registrations, responsive overview, tips and dependency
preservation. #107/#108 and the unresolved Ethernet/DHCP incident #111 need
physical review; #111 requires explicit maintainer sign-off. An unpublished
v0.0.0 build cannot upgrade v1.1.0 and must not bypass downgrade protection;
internal `v1.2.0-beta.N` builds (workflow artifacts only, #108) can.


[← Back to the README](../README.md)

Before some releases, the maintainer may publish a pre-release
(`vX.Y.Z-beta.N` or `vX.Y.Z-rc.N`) and ask for help testing it. This page is
the checklist for that: what to test, what should happen, and how to report
it. A pre-release is not offered to anyone automatically; you install it only
by its tag. Its release notes say what it is meant to test and which
platforms it covers. A platform they do not list is not part of the test, even
if this page mentions it.

## Before you start

- **Use something you can lose.** A virtual machine, a spare user account, or
  a computer with a backup of your own (your `~/.zshrc`, `~/.zprofile`,
  PowerShell profile and terminal settings). SSC makes its own backup before
  every change, but the pre-release is what is being tested.
- **Note what you start from.** Operating system and version, CPU
  (Apple silicon, x86-64 or ARM64), and, for PowerShell, `$PSVersionTable.PSVersion`.
  Keep a copy of the files SSC will change, so you can compare them after a
  restore (`diff`, or `Compare-Object` in PowerShell).
- **Never share** passwords, tokens, the contents of your own profiles,
  personal paths or unredacted logs. Replace your user name and host name with
  `USER` and `HOST` in anything you paste.

## Install it

On macOS and Linux, use the commands in
[Installation: Pre-releases for testing](INSTALLATION.md#pre-releases-for-testing).
They check `get.sh` against the release's `SHA256SUMS` first.

On Windows, only if the release notes list `get.ps1` for this pre-release,
download it from the pre-release's own page (not a `latest` link), read it,
and run it as its header shows. Start with `-DryRun`.

## Checklist

Test what you can; one scenario done carefully helps more than many done
quickly. Each scenario has a number to give in your report.

| # | Scenario | What to do | What should happen |
| --- | --- | --- | --- |
| 1 | First installation, macOS or Linux | `bash get.sh`, answer the questions, open a new terminal | The prompt and `tips` work. `ssc update check` says the pre-release is newer than the latest release. |
| 2 | Your existing configuration | The same, on an account with its own `~/.zshrc` (aliases, plugins, `PATH` changes) | SSC asks before importing your aliases. Your own settings go in `~/.zshrc.local`. |
| 3 | Restore | `ssc-restore`, then compare with your copy | Your files from before SSC are back as they were. What SSC installed is listed with commands to remove it; nothing is removed for you. |
| 4 | Update from the latest release | Install the latest release, then `bash get.sh --update` with the pre-release's `get.sh` | It says "Updating … from vA to vB", keeps your choices and names its backup. |
| 5 | Interruption | Press Ctrl+C while the shell is being set up; separately, close the terminal window at the same point | Ctrl+C rolls back that attempt's configuration changes. After a closed window, the next run offers to recover. |
| 6 | PowerShell 7 on macOS or Linux | With `pwsh` already installed, answer yes to **Set up PowerShell 7 as well?**, open `pwsh` | The prompt loads. Your own profile lines still apply after SSC's block. `ssc update --no-powershell` takes the block out. |
| 7 | PowerShell 7 on Windows (x86-64 or ARM64) | `get.ps1`, choose PowerShell 7, review the package list | Only missing packages are installed, native for your CPU. One marked block in your profile loads SSC. `-Restore` takes SSC's Windows changes out and lists the packages with commands to remove them. |
| 8 | WSL2 | `get.ps1`, choose an Ubuntu or Debian distribution | Windows is prepared, and `get.sh` sets up Zsh inside WSL. |
| 9 | Both at once | `get.ps1`, choose PowerShell 7 and a distribution | Each is set up in turn, and a summary lists each one as done or not finished. |
| 10 | Saying no | Decline a step: an administrator prompt (UAC), a restart, a new distribution, the package list | That step is skipped and the script says what it did not do (for example "Nothing was changed in WSL."). |
| 11 | Back to the latest release | `ssc-restore` with the pre-release, then install the latest release as usual | The latest release installs cleanly. `ssc-update` with the pre-release still installed changes nothing. |

If something looks wrong but you are not sure, report it as "not sure": that
is useful too.

## Report

Open an issue with the **Pre-release feedback** form. It asks for:

- the SSC version (`cat ~/.local/share/ssc/version`), the scenario number, and
  your operating system, CPU and, for PowerShell, its version;
- what you did, what you expected and what happened;
- the relevant lines of output, with personal details replaced.

Optionally, add the output of

```sh
python3 ~/.local/share/ssc/installer/dependencies.py observe
```

It lists, without paths, which tools SSC found, where they come from, which
CPU they are built for and SSC's last check of them. It changes nothing and
uses no network. Read it before you paste it.

If you find what looks like a security problem, do not post the details in
an issue or this form. [SECURITY.md](../SECURITY.md) says how to report it
privately.
