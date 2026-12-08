# Technical decisions

Accepted decisions that later work must not undo by accident. Each links
its evidence. A decision changes only by a new maintainer decision, recorded
here with the date. The baseline is `DESIGN_PRINCIPLES.md`; this file only
adds specific choices. Proposals and open questions live in their issues.

| Decision | Why | Source | Reconsider when |
| --- | --- | --- | --- |
| Official distribution images only: Ubuntu and Debian from `wsl --install`; no custom images or forks. | Users get vendor updates and support; SSC ships no OS. | #93, #95 | A vendor stops publishing WSL images. |
| Arch Linux waits for v1.4.0. | Scope of v1.2.0. | #39, #72 | Planning v1.4.0. |
| No password automation in a distribution's first run; the vendor's own setup asks. | Credentials stay with the user and the vendor's tool. | #93 | Never without a security review. |
| Exception: SSC changes the login shell to Zsh only for an account it saw being created in a distribution it installed, and only from Bash or sh. It says so in the summary and restores it unless the user changed it. | The first ordinary terminal must be SSC Zsh. | #93 (approved 2026-12-07), #95 | A distribution starts Zsh without it. |
| `get.sh` stays the only code that configures Zsh; `get.ps1` prepares Windows and hands over. | One installer framework. | #6, #38 | Never. |
| Windows lifecycle reuses the release's `get.ps1`, never a second installer. Restore/default-shell prefer the exact installed version's verified local recovery copy; same-release online fallback checks SHA256SUMS. Update remains intentionally online. Restore of PowerShell keeps WSL and Zsh. | Reuse release verification and ownership. | #94, #102, #103 | A signed-script requirement. |
| gsudo: default-enabled with opt-out, but automatic delivery only after #67 validates a route that keeps Microsoft `sudo` and command resolution intact. Until then native `admin` (RunAs). Not a v1.2.0 release blocker (2026-12-07). | WinGet and MSI packages add a `sudo` name or a machine PATH entry. | #96, #67, #94 | #67's validation is done on real Windows. |
| No Windows debloat or desktop customization. | Outside SSC's purpose. | #54, #55 | Never. |
| Agent instructions and skills come from `.apm/` (Microsoft APM); generated files are never edited by hand. | One source for every agent. | #43, #99 | APM is replaced. |
| v1.2.0 is release stabilization: no new product features before it ships (2026-12-07). | One coherent, verified candidate. | #72 | v1.2.0 is released. |
| UEFI guidance and the restart into UEFI with continuation are v1.2.0 scope; they are described as tested only after the physical-PC checks in `docs/TESTING.md` ("Virtualization off") pass (2026-12-07). | No hosted runner has virtualization off or a firmware restart. | #89, #90, #100 | Those checks are done. |
| #103 (profile side of #94) stays its own PR after #91, retargeted when #91 merges; #91 is not changed for it (2026-12-07). | #91 is under the maintainer's own test. | #91, #103 | #91 merges. |
| No lazy loading of PSFzf without a measured startup benefit (2026-12-07). | Principle 2 asks for measurement first. | #94 | A measurement shows a material gain. |
| renemarc/dotfiles research is complete: no product action. Its one takeaway, a cross-shell capability table, stays the format for documenting verified Zsh and PowerShell 7 behavior in `docs/USAGE.md` (2026-12-07). | Everything else it offers SSC already has or rejects. | #104, #94 | Never. |
| Security reports go through GitHub private vulnerability reporting only; `SECURITY.md` names no other channel. It must be enabled before `SECURITY.md` is published (2026-12-07). | One private channel the maintainer controls. | #48 (SSC-A04), #86 | The maintainer chooses another channel. |
| Exception to the v1.2.0 freeze: PowerShell 7's startup tips ship in v1.2.0 as part of PowerShell parity, built on the profile's existing mechanisms (no separate tips framework), with their own `tips on`/`off` setting apart from Zsh's. PSReadLine highlighting of unknown commands is out of scope (2026-12-08). | Zsh's startup screen has a tip; PowerShell's did not. Narrow, and it reuses what `ssc tips` already reads. | #94 | v1.2.0 is released. |
| The findings of the first manual Windows test are v1.2.0 fixes, not features: the overview fits the window on every platform (full layout from 100 columns, compact with a small logo from 80, no logo below, the full layout without a terminal), PowerShell's prompt has Zsh's shape and a short path, Terminal profiles are named `SSC - NAME` and PowerShell's starts in the home folder, and the installer's messages give commands one can type (2026-12-08). | Each was seen on the maintainer's PC; the Mac already had the width rule. | #94, `docs/HANDOFF.md` | A layout or the theme changes. |

Implementation constraints from #107/#111 and the takeover request (2026-12-09):
recovery staging/promotion preserves the previous installer through an
interrupted update; manual recovery commands verify integrity. Windows restore
leaves dependencies installed and prints no removal commands. The Ethernet
incident has no established causal link; #111 requires explicit maintainer
sign-off before clearing its gate. These do not authorize a release.
