# Security

## Reporting a problem

Please do not post the details of a security problem in a public issue,
discussion or pull request.

- If this repository's **Security** tab has **Report a vulnerability**, use
  it. Only the maintainers see the report.
- If it does not, open an issue that says only that you have found a security
  problem: no details, no steps and no proof of concept. The maintainer will
  reply there with a private way to send it.

A useful report has the SSC version (`cat ~/.local/share/ssc/version`), your
operating system and CPU, the steps, and what someone could do with the
problem. Leave out passwords, tokens, the contents of your own profiles and
personal paths.

SSC is maintained by volunteers, so there is no fixed response time. You
will hear back in the issue or the report. Say whether you want to be
credited when the fix is released.

## What to report

- The installers (`get.sh`, `get.ps1`, `install.sh` and the Python files
  they run) and the files of a release.
- The configuration SSC installs for Zsh and PowerShell.

Examples: running something that was not checked, changing or deleting files
SSC does not own, losing your files during an update or a restore, or using
administrator rights, `sudo` or Touch ID for more than SSC asked you for.

Problems in the tools SSC installs (Homebrew, APT and WinGet packages, Oh My
Zsh, Powerlevel10k, Oh My Posh and the others) belong to those projects.
Report them there. Tell SSC too if SSC's way of installing or using them
makes the problem worse.

## Versions

Fixes go into the latest release; update with `ssc update`. Older releases
get no separate fixes. Pre-releases (`-beta.N`, `-rc.N`) are for testing.
Report a problem in one the same way.

## Checking what you install

[Review the installer before running it](docs/INSTALLATION.md#review-the-installer-before-running-it)
shows how to check `get.sh` against the release's `SHA256SUMS` and read it
before it runs. It also says what those checks do not prove: the checksums
come from the same release as the files.
