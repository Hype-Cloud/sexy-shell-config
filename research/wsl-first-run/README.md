# First run of a new WSL distribution (issue #93)

How official Ubuntu and Debian WSL distributions run their first-run setup
(OOBE), and how `get.ps1` takes a new distribution from download to SSC's Zsh
without a Linux command typed by the user. Research and evidence for
[#93](https://github.com/Hype-Cloud/sexy-shell-config/issues/93); parent
[#6](https://github.com/Hype-Cloud/sexy-shell-config/issues/6). Arch Linux is
deferred to v1.4.0 ([#39](https://github.com/Hype-Cloud/sexy-shell-config/issues/39)).

Status, 2026-12-07. Each finding is marked by how it is known:
**[doc]** documented upstream, **[src]** read in upstream source,
**[exp]** run here, **[CI]** run on a hosted Windows runner with real WSL2,
**[hw]** run on a physical Windows computer. Nothing here is **[hw]** yet.

## Result

| Step | What `get.ps1` does | Prompts the user sees |
| --- | --- | --- |
| 1. Download | `wsl --install --distribution NAME --no-launch` (Microsoft's catalog, unchanged) | "Install NAME in WSL now?" |
| 2. Prepare | As root, before any account exists: `wsl -d NAME -u root --exec sh -s -- prepare TOKEN < first-run.sh`. Checks `ID` (Ubuntu or Debian), installs curl and CA certificates if missing, notes the accounts already there (`/var/lib/sexy-shell-config/wsl-first-run`), writes this run's one-shot handoff `/etc/profile.d/00-ssc-first-run-TOKEN.sh`. | none |
| 3. Account | `wsl -d NAME` with `SSC_FIRST_RUN=TOKEN` in `WSLENV`: the distribution's own setup runs unchanged. | user name, password twice (both distributions); Ubuntu's Insights consent |
| 4. Handoff | The login shell WSL starts after the setup reads the handoff, which ends it (token matches, not root). Then `finish TOKEN` removes this run's handoff as root, also after a failure, and `adopt UID` notes the new default user as the account SSC set up (only one that did not exist at step 2). | none |
| 5. SSC | The existing path: `get.sh` from the pinned release, SHA-256 checked, as the new default user. | `get.sh`'s menu and options, `sudo` password for APT |
| 6. Login shell | For a distribution whose first run SSC did (this run or an interrupted earlier one), after `get.sh` succeeded and SSC's state is there: `login-shell UID` as root (`usermod --shell /usr/bin/zsh`), only for the adopted account, only from the shell `adduser` gave it, and only once (the shell it had is kept first); then checked as that account and named in the summary. A restore through `get.ps1` runs `restore-login-shell UID`. | none |

The first ordinary session afterwards (`wsl -d NAME`, the Start menu, the
distribution's own Windows Terminal profile, SSC's profile) is SSC's Zsh as
the new account. Without step 6 it would be Bash, because SSC otherwise never
changes a login shell (see [Decisions](#decisions)).

Preparation before the account (#93 asks for it "where safely supported"):
the system check and curl run before the account exists. SSC's own packages
and files are not installed before it: `get.sh` installs them as the account
with `sudo`, so they are recorded as SSC's (dependency inventory, cleanup).
Installing them as root earlier would record them as pre-existing and hide
them from cleanup. Pre-downloading them is a possible later optimization.

## WSL (source: microsoft/WSL at `b2145a3`, 2026-12-04)

- **[src]** OOBE runs only for a session without a command:
  `src/windows/service/exe/WslCoreInstance.cpp:233` sets
  `LxInitCreateProcessFlagAllowOOBE` only when `RunOOBE` is set and both the
  file name and command line are empty. `wsl -d NAME -u root --exec ...` never
  starts it, and it waits while an OOBE of the same instance runs (`:183`).
- **[src]** The OOBE command runs as root through `/bin/sh -c`
  (`src/linux/init/init.cpp:686`). If it fails, the session exits and
  `RunOOBE` stays set, so the next plain session runs it again
  (`init.cpp:731`, `WslCoreInstance.cpp:325`). On success WSL clears `RunOOBE`
  and writes `DefaultUid` from `oobe.defaultUid` in
  `/etc/wsl-distribution.conf` (`WslCoreInstance.cpp:328-334`).
- **[src]** After the OOBE the process continues as the default UID, and the
  default shell starts as a login shell (`argv[0]` with `-`, `init.cpp:795`),
  so `/etc/profile` and `/etc/profile.d/*.sh` run.
- **[src]** The OOBE command and that shell get the same environment block
  (`init.cpp:1091`, used at `:688` and `:878`), built from the Windows side,
  so a variable listed in `WSLENV` reaches the shell after the OOBE.
- **[src]** Registry, per user, without starting the distribution:
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Lxss\{GUID}` has
  `RunOOBE` (DWORD, default 0), `DefaultUid` (default 0) and `Flavor`
  (`DistributionRegistration.h:98-107`). Legacy Store distributions have no
  `RunOOBE`; `get.ps1` offers the seamless path only where it is 1.
- **[doc]** `wsl --install --no-launch`, `--user`, `--exec`, `WSLENV`:
  [WSL commands](https://learn.microsoft.com/windows/wsl/basic-commands),
  [WSLENV](https://learn.microsoft.com/windows/wsl/filesystems#share-environment-variables-between-windows-and-wsl-with-wslenv),
  [custom distributions and OOBE](https://learn.microsoft.com/windows/wsl/build-custom-distro).

## The catalog (DistributionInfo.json, read 2026-12-07)

**[exp]** From `https://raw.githubusercontent.com/microsoft/WSL/master/distributions/DistributionInfo.json`.
`Ubuntu` and `Debian` are modern (`.wsl`, tar-based) distributions with x64
and ARM64 images; both also still have legacy Store entries
(`9PDXGNCFSCZV`, `9MSVKQC78PK6`), which `wsl --install` does not use for the
modern names.

| Name | Version | x64 image | SHA-256 (catalog = download) |
| --- | --- | --- | --- |
| `Ubuntu` (catalog default) | 26.04.1 | `releases.ubuntu.com/26.04.1/ubuntu-26.04.1-wsl-amd64.wsl` | `48d56724b5c8e60f24893e83e73bbb58c60b3ca22fba3da977075420acd54104` |
| `Debian` | 13 (trixie) | `salsa.debian.org/.../Debian_WSL_AMD64_v1.26.0.0.wsl` | `5ec7dc68216e75d1d4d4761474e99d8461a98d316537110314b137122a879e0f` |

Also listed: `Ubuntu-26.04`, `-24.04`, `-22.04`, `-20.04` and `archlinux`
(x64 only). SSC installs only `Ubuntu` and `Debian`; an installed
`Ubuntu-24.04` with its first run pending is offered too (same mechanism, not
tested).

## Ubuntu 26.04.1 (wsl-setup)

**[exp]** From the image: `/etc/wsl-distribution.conf` has
`[oobe] command = /usr/lib/wsl/wsl-setup`, `defaultUid = 1000`,
`defaultName = Ubuntu-26.04`; `/etc/wsl.conf` has `[boot] systemd=true`.
`wsl-setup` ([ubuntu/wsl-setup](https://github.com/ubuntu/wsl-setup)):

1. reads the Windows user name through `powershell.exe` (interop) to prefill
   the account name, and copies the Ubuntu Sans Mono font into the Windows
   user's fonts;
2. waits for cloud-init (`wait-for-cloud-init`, only with systemd running),
   then writes `/etc/cloud/cloud-init.disabled`;
3. if an interactive account with UID 1000 or more exists (made by
   cloud-init, say), uses it; else asks "Create a default Unix user account:"
   and runs `adduser`, which asks for the password, then adds it to
   `adm,cdrom,sudo,dip,plugdev`;
4. writes `[user] default=NAME` to `/etc/wsl.conf`;
5. runs the Ubuntu Insights consent question, prefilled with `y`.

The image has curl, git and python3, no zsh; `sudo` is `sudo-rs` through
alternatives. `adduser` gives new accounts `/bin/bash`.

### cloud-init (evaluated, not used)

**[doc]** Ubuntu's WSL datasource reads user data from
`%USERPROFILE%\.cloud-init\` (`<DistroName>.user-data`, then
`<Distro>-<Version>.user-data`, then `default.user-data`; the most specific
file wins) and runs before `wsl-setup` creates an account
([Ubuntu WSL: cloud-init](https://documentation.ubuntu.com/wsl/latest/howto/cloud-init/)).
It could install packages and even create the account. Not chosen:

- creating the account needs its password in the user data (or none), which
  #93 rules out (no unattended passwords, no empty passwords);
- the files are per Windows user and shared by every Ubuntu instance, and a
  distro-specific file SSC wrote would replace a user's own
  `default.user-data` for that instance;
- it is Ubuntu only. Root preparation with `--exec` works the same on both.

`get.ps1` leaves cloud-init alone. A user's own `default.user-data` still
applies: the preparation's boot runs cloud-init, and if that creates an
account, `wsl-setup` skips its question and SSC installs for that account.

## Debian 13 (oobe.sh)

**[exp]** `/etc/wsl-distribution.conf`: `[oobe] command = /usr/lib/wsl/oobe.sh`,
`defaultUid = 1000`, `defaultName = Debian`; `/etc/wsl.conf`:
`[boot] systemd=true`. `oobe.sh` (Debian's
[WSL repository](https://salsa.debian.org/debian/WSL)): exits 0 if UID 1000
exists; else asks "Enter new UNIX username:", runs
`adduser --uid 1000`, which asks for the password, and adds the account to
`adm,cdrom,sudo,dip,plugdev`. The image has sudo, no curl, git, python3 or
zsh.

## Experiments (chroot, 2026-12-07)

The official images, unpacked as they are and run through `chroot` on x86-64
Linux with `tools/chroot.sh`. This runs their own scripts, `/etc/profile`,
APT, `adduser` and `sudo`, but **not WSL**: steps that depend on WSL itself
(when the OOBE starts, `RunOOBE`, `DefaultUid`, `WSLENV`) are simulated as the
source above describes. They are checked for real by the windows-integration
workflow (`tests/windows/Test-WslIntegration.ps1`).

| Check | Ubuntu 26.04.1 | Debian 13 |
| --- | --- | --- |
| `first-run.sh prepare` as root, script on stdin | pass (curl present) | pass (curl and CA certificates installed with APT) |
| The distribution's own OOBE, answered like a person, creates UID 1000 in group sudo | pass (also `[user] default=` written) | pass |
| Its login shell (`bash -l`) with the token ends at once with code 0 and the message, no prompt | pass | pass |
| Without the token, with a wrong token, and as root: the shell stays | pass | pass |
| `finish` removes it, twice is fine, a foreign file is refused | | pass |
| `get.ps1`'s exact Linux command as the new account (pinned `get.sh` from a local `v0.0.0` build, `sudo` with the new password) installs SSC; `~/.zshrc` owned by the account | pass | pass |
| `adopt 1000`; `login-shell 1000` changes it (exit 0), again changes nothing (exit 6); login shell `/usr/bin/zsh` | pass | pass |
| `restore-login-shell 1000` gives `/bin/bash` back; a later `login-shell` keeps it (exit 6); no handoff file left (swept) | pass | pass |
| The account's ordinary login session is Zsh, as that user, in its HOME, with SSC's `ssc` loaded | pass | pass |

Reproduce (as root on a disposable Linux machine; GNU tar keeps the images'
absolute symlinks, which the chroot needs):

```sh
mkdir -p /root/wslroots/debian
curl -fLo debian.wsl "$(python3 -c 'import json,urllib.request as u;d=json.load(u.urlopen("https://raw.githubusercontent.com/microsoft/WSL/master/distributions/DistributionInfo.json"));print([i for i in d["ModernDistributions"]["Debian"] if i["Name"]=="Debian"][0]["Amd64Url"]["Url"])')"
tar --numeric-owner -xpzf debian.wsl -C /root/wslroots/debian
tools/chroot.sh /root/wslroots/debian sh -s -- prepare 0123abcd < ../../wsl/first-run.sh
python3 tools/oobe_test.py /root/wslroots/debian /usr/lib/wsl/oobe.sh
# A v0.0.0 build as in .github/workflows/windows-integration.yml, copied with
# a curl shim (tests/windows/Start-GetPs1.ps1) to /root/wslroots/debian/opt/ssc-test:
python3 tools/e2e_test.py /root/wslroots/debian ../../wsl/first-run.sh GET_SH_SHA256
```

For Ubuntu, `oobe_test.py` passes `WSL_DISTRO_NAME`, which WSL sets.

The experiments were run three times: while developing, again on freshly
extracted images after the harnesses moved to `tools/pty_driver.py`, and
a third time with adoption, the once-only login-shell decision and restore,
on Ubuntu 26.04.1, Ubuntu 24.04.5 and Debian 13 (all pass) and, for
information, Ubuntu 22.04.5: there the first run works, but SSC's installer
stops (no `eza` package; 22.04 is not a supported version), so the login
shell stays Bash, as it should.

**The harnesses never wait without a bound.** `tools/pty_driver.py` (tested
by `tests/test_pty_driver.py`) gives every run a total timeout, an idle
limit (no output and nothing it can answer: most likely a question it does
not expect) and a cap on default answers. When one is hit it says which
prompts it still waited for and shows the last line, then ends the whole
process group and reaps it. The Windows harness (`tests/windows/ConsoleDriver.psm1`)
does the same with a total, a per-step and an idle limit, and ends the
process tree with `taskkill /T`; its direct `wsl.exe` calls are bounded too.
Only the harnesses know the vendors' prompt texts (in English), and only to
answer them for a throwaway test account: with the second run, the bounded
driver turned two harness mistakes into a clear failure within 30 seconds
instead of a hang (Ubuntu's consent answer comes with `y` already typed in).

## Decisions

- **Root preparation with `--exec`, not cloud-init**, for both distributions
  (above).
- **The distribution's own OOBE runs unchanged.** SSC does not replace,
  wrap, skip or answer it, and never sees the password.
- **The installer reads no prompt text.** What `get.ps1` and
  `first-run.sh` act on is independent of the language and version of the
  vendor's setup: WSL's `RunOOBE` and `DefaultUid` registry values, exit
  codes, `os-release`'s `ID`, the account's UID, and the token in the
  handoff. A vendor that rewords or translates its questions changes
  nothing for SSC.
- **The shell after the OOBE is ended by a one-shot `/etc/profile.d` file**,
  not by asking the user to type `exit`. It acts only with this run's random
  token in `SSC_FIRST_RUN` (from `WSLENV`) and never for root, so a session
  started any other way, by the user or after a crash before `finish`, is
  untouched. If the account's shell does not read `/etc/profile` (a shell
  cloud-init chose, say), nothing breaks: the user sees a prompt and `get.ps1`
  says to type `exit`.
- **Zsh as login shell, only for an account SSC watched being created.**
  This is the one exception to "SSC never changes your login shell", and it
  is what makes the first ordinary session SSC's Zsh, as #93 requires.
  Existing distributions keep their login shell; SSC's Windows Terminal
  profile runs `wsl.exe --distribution NAME --cd ~ --exec /usr/bin/zsh -l`.
  `chsh -s /bin/bash` undoes it. Confirmed by the maintainer (2026-12-07),
  with these limits: never an existing initialized account; the original
  shell kept and restored unless the user changed it since; the summary says
  what happened.
- **Durable, minimal state for retries.** One root-owned file,
  `/var/lib/sexy-shell-config/wsl-first-run` (key=value lines), holds the
  accounts there at `prepare`, the adopted account, and the login-shell
  decision with the shell it replaced, written atomically before `usermod`.
  `get.ps1` decides from that file, not from what happened in its own run,
  so a run stopped between the account setup, the SSC installation and the
  login shell is finished by the next one. Not adopted (a crash between the
  setup and `adopt`) fails safe: the account is then treated as existing and
  its login shell is never changed.
- **One handoff file per run.** `00-ssc-first-run-TOKEN.sh`: `finish` removes
  only its own, so two runs at once never remove each other's, and
  `login-shell` removes any an interrupted run left once the account exists
  (no setup can need one then). Every file is checked for SSC's marker line
  before it is replaced or removed.
- **Recovery never unregisters a distribution or deletes data in it.** A
  failed or canceled account setup leaves `RunOOBE` set; the next run offers
  the distribution again as "not set up yet" and continues.

## Open (needs a real Windows computer or the hosted WSL2 run)

- WSL starting the OOBE, `WSLENV` reaching the shell after it, `RunOOBE` and
  `DefaultUid` after success and after a canceled setup: hosted CI
  (windows-integration) first, then physical x64 hardware.
- Ubuntu's `powershell.exe` interop call and font copy during `wsl-setup`
  under `get.ps1`'s console.
- ARM64 images, Ubuntu 24.04 under real WSL2, a user's own cloud-init user data,
  `/etc/wsl.conf` `[user] default` together with `DefaultUid`.
