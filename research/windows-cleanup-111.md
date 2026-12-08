# Windows dependency-cleanup investigation (#111)

Reviewed 2026-12-09. Status: conservative mitigation implemented; physical
root cause unresolved. This file contains no raw personal logs or network
identifiers. The evidence supplied in #111 is authoritative for the incident;
the raw private archives were not available in this takeover workspace.

## What the evidence establishes

The maintainer reported loss of wired connectivity after manually running
SSC's printed removal commands. SSC restore itself did not uninstall these
programs. The old printed commands were still part of SSC's supported UX and
warranted mitigation.

The three evidence comments on [#111](https://github.com/Hype-Cloud/sexy-shell-config/issues/111)
report review of WinGet, System and other Windows event exports:

| Local CET time, 2026-12-08 | Reported observation |
| --- | --- |
| 22:53:53-22:56:40 | Six successful removals: Oh My Posh, Fastfetch, zoxide, fzf, eza, PowerShell. Oh My Posh and PowerShell used MSIX removal; the four other tools used WinGet portable removal. |
| 23:01:16 | First recorded NetworkProfile disconnect, 4m36s after the last removal completed. This is not necessarily the actual onset. |
| 23:12:00, 23:15:20, 23:18:06 | Wired DHCP Admin failures (1001, 0x79); prior diagnostics reported APIPA, no gateway and a 100 Mbps negotiated link. |
| 23:13:30 | USB Wi-Fi had a lease. Its driver errors must not be attributed to the wired controller. |
| 23:25:31 | After full shutdown/boot, NetworkProfile reported IPv4 Internet. Maintainer reported working speed tests. |

System export showed no direct wired-controller/NDIS failure or driver
uninstall. Its DNS/NRPT errors and boot-time filter/switch activity do not
establish cause. Empty DHCP/NDIS operational sections were collected with
errors suppressed, so disabled/unavailable channels cannot be distinguished
from channels with no events. Exact initial failure time, recovery action,
current wired link speed and NordLwf binding state remain unconfirmed here.
Do not repeat collection from the working machine merely to fill the gap.

Source evidence comments:
[WinGet](https://github.com/Hype-Cloud/sexy-shell-config/issues/111#issuecomment-7533437285),
[System](https://github.com/Hype-Cloud/sexy-shell-config/issues/111#issuecomment-7533475749),
[event channels](https://github.com/Hype-Cloud/sexy-shell-config/issues/111#issuecomment-7533559926).

## Candidate and upstream source review

At `9c11d6d`, `Restore-WindowsSetup` leaves packages installed and uses
`Get-SscPackageNotes`; the former bulk removal UX had already been removed.
No adapter reset, DHCP configuration, driver removal, VPN/filter unbinding or
network-component uninstall was found in the candidate's restore/cleanup
path. Firmware/WSL setup is a separate, consented installation path; no such
operation is inferred from this incident.

The six version-specific manifests were read from Microsoft's winget-pkgs
repository. Their observed content blob hashes are recorded below so a later
edit is detectable. These are present repository manifests, not proof that
the installed packages had identical historical bytes or scope.

| Package / manifest version | Declared mechanism relevant to logs | Observed manifest blob |
| --- | --- | --- |
| [Oh My Posh 33.4.2](https://github.com/microsoft/winget-pkgs/blob/master/manifests/j/JanDeDobbeleer/OhMyPosh/33.4.2/JanDeDobbeleer.OhMyPosh.installer.yaml) | appx/MSIX, x64/ARM64. Current display/install metadata says 33.4.1.0 while issue logs report 33.4.2.0; do not silently equate these identities. | `3e4afeab8e39545d5b9ec21e158328136d9bd232` |
| [Fastfetch 2.72.0](https://github.com/microsoft/winget-pkgs/blob/master/manifests/f/Fastfetch-cli/Fastfetch/2.72.0/Fastfetch-cli.Fastfetch.installer.yaml) | ZIP with portable fastfetch/flashfetch executables | `28a031f0a3f41ad7e40d6ee7d6d6e25d48f3b64e` |
| [zoxide 0.10.0](https://github.com/microsoft/winget-pkgs/blob/master/manifests/a/ajeetdsouza/zoxide/0.10.0/ajeetdsouza.zoxide.installer.yaml) | ZIP with portable executable | `01760fd647edb521878444307e158ed0c6eaaaa3` |
| [fzf 0.75.0](https://github.com/microsoft/winget-pkgs/blob/master/manifests/j/junegunn/fzf/0.75.0/junegunn.fzf.installer.yaml) | Portable ZIP and machine-scope MSI alternatives; SSC explicitly selects portable, consistent with the reported removal log | `af0cdb7fa9a9e98458b7c8b12034a1f6af30634b` |
| [eza 0.23.5](https://github.com/microsoft/winget-pkgs/blob/master/manifests/e/eza-community/eza/0.23.5/eza-community.eza.installer.yaml) | x64 ZIP with portable executable | `e5ab6685fc5b4f6a7afc28e7c1ddf42f4090cd11` |
| [PowerShell 7.7.0.0](https://github.com/microsoft/winget-pkgs/blob/master/manifests/m/Microsoft/PowerShell/7.7.0.0/Microsoft.PowerShell.installer.yaml) | MSIX bundle, x64/x86/ARM64 | `29b6cb7647bb2b91582a24d45931b362534497b7` |

[WinGet UninstallFlow.cpp](https://github.com/microsoft/winget-cli/blob/master/src/AppInstallerCLICore/Workflows/UninstallFlow.cpp)
(observed blob `52221ec2ea4ce9d98b747dd42a62a4ce218f768d`) dispatches installed
package types to their appropriate uninstaller. MSIX uses deployment removal;
portable uses `PortableUninstallImpl`.
[PortableFlow.cpp](https://github.com/microsoft/winget-cli/blob/master/src/AppInstallerCLICore/Workflows/PortableFlow.cpp)
(blob `094f1c1373dd4f5c9c629dc1be05fc6113d2b254`) calls the portable installer's
uninstall operation, with its recorded package state and configured purge
behavior. The incident log review reported package-local file/ARP deletion.
Current upstream source was reviewed, not rebuilt or matched to the incident's
WinGet 1.29.380 executable. No inference of absent indirect effects is made.

These mechanisms and the event gap make portable executable removal a less
direct explanation than a network driver operation, but that is a prioritizing
inference, not exclusion or proof of another cause. Link negotiation, DHCP,
VPN/filter and DNS/NRPT observations describe different layers. None can be
substituted for a demonstrated causal chain.

## Mitigation and ownership limits

- Restore keeps every dependency, prints no uninstall command, and removes
  only SSC-owned configuration under existing compare-before-restore rules.
- PowerShell and Git are explicitly kept, as are unknown IDs. Other tools
  are optional to SSC after restore, not proven safe to remove elsewhere.
- The inventory records successful install IDs. It lacks current exact
  version/scope/instance identity and cannot prove exclusive ownership,
  preexisting registrations, later upgrades/reinstalls, dependencies or sharing.
  No automatic removal or bulk cleanup is appropriate on that evidence.
- Documentation directs independent removal decisions to native per-app
  settings, one app at a time after checking identity and other uses. Stale
  registration gets repair advice, without force uninstall or registry edits.
- Regression coverage checks cleanup output, protected and unknown IDs,
  unchanged package state, scoped preservation and offline lifecycle recovery.

## Remaining verification

A faithful reproduction needs a disposable Windows VM/snapshot first, exact
package versions/scopes, a network baseline, one removal at a time and at
least the observed several-minute interval afterward. Observe link speed,
IPv4/APIPA, DHCP, routing, DNS, VPN/filter bindings and WSL/Hyper-V state;
record only sanitized comparisons and retain a way back. Do not install or
remove unrelated packages. A virtual NIC pass cannot validate the original
physical Realtek controller/filter combination.

No controlled package-removal reproduction or physical network experiment was
run in this workspace. The conservative product mitigation can be tested in
hosted CI without uninstalling dependencies. Actual Ethernet root cause,
current physical link/binding state and residual indirect effects remain
unverified. Do not perform destructive reproduction on the maintainer's
working PC. #111 remains a release blocker until review and explicit maintainer
sign-off, even if the automated suite and the revised restore pass.
