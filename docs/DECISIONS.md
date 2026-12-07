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
| Windows `ssc update`, `ssc restore` and `ssc default-shell` run the release's `get.ps1`, checked against the release's `SHA256SUMS`; no second installer. Restore of PowerShell keeps WSL and Zsh. | Reuse release verification and ownership. | #94, #102, #103 | A signed-script requirement. |
| gsudo: default-enabled with opt-out, but automatic delivery only after #67 validates a route that keeps Microsoft `sudo` and command resolution intact. Until then native `admin` (RunAs). | WinGet and MSI packages add a `sudo` name or a machine PATH entry. | #96, #67, #94 | #67's validation is done. |
| No Windows debloat or desktop customization. | Outside SSC's purpose. | #54, #55 | Never. |
| Agent instructions and skills come from `.apm/` (Microsoft APM); generated files are never edited by hand. | One source for every agent. | #43, #99 | APM is replaced. |
