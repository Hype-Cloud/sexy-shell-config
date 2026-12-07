# CI and release lifecycle

[Architecture overview](../ARCHITECTURE.md)

Branch pushes and pull requests run the shared CI workflow. Release builds reuse that workflow and proceed only after its checks pass. Two heavier workflows run only on demand: the macOS bootstrap workflow exercises `get.sh` on an Apple Silicon runner after moving Homebrew aside, and the Windows integration workflow exercises `get.ps1` with real WSL2.

```mermaid
flowchart TD
    Branch["Branch push or pull request"] --> CI["Shared macOS, Linux and Windows CI"]
    CI --> Result["Report checks"]
    Demand["Manual dispatch or windows-integration label"] --> Build["Build v0.0.0 archive, get.sh and get.ps1 as the release does"]
    Build --> WSL["windows-2025: get.ps1 to get.sh in Ubuntu and Debian, PowerShell 5.1 and 7"]
    Build --> Native["windows-2025 and windows-11-arm: get.ps1 -PowerShell with real WinGet, native x64 and ARM64"]
    Release["Tag push or manual Release dispatch"] --> Verify["Run shared CI at the selected ref"]
    Verify --> Checked{"Shared CI passed?"}
    Checked -->|"No"| Stop["Stop before packaging"]
    Checked -->|"Yes"| Archive["Validate version and build git archive"]
    Archive --> Scan["Scan extracted files and compare rebuilt bytes"]
    Scan --> Render["Inject version and archive SHA-256 into get.sh"]
    Render --> RenderWin["Pin version, get.sh and archive SHA-256 in get.ps1; check ASCII and syntax"]
    RenderWin --> Sums["Generate and verify SHA256SUMS"]
    Sums --> Mode{"Build mode?"}
    Mode -->|"Manual dispatch without tag"| Artifact["Upload v0.0.0 test artifact"]
    Mode -->|"Tag push or dispatch with tag"| Draft["Verify tagged commit and create draft release"]
    Draft --> Review["Maintainer reviews and publishes manually"]
```

- **CI.** The macOS job checks Bash, Zsh and AppleScript syntax, scans Git history with Gitleaks and runs the Python suite. macOS and the Ubuntu/Debian jobs also exercise installation, startup and restore in temporary homes. The macOS job checks native tool architecture and exercises iTerm2 preference setup and restore.
- **Windows.** The CI job on `windows-2025` runs `get.ps1` dry runs in Windows PowerShell 5.1 and PowerShell 7 and checks that nothing was written, then the Pester tests in `tests/windows/`, which simulate what a hosted runner cannot do: restart and RunOnce continuation, a refused administrator prompt, missing virtualization, declined questions, failed installations, missing WinGet and the answers to the list of environments. The integration workflow, by hand or while a pull request has the `windows-integration` label, builds the test release, serves its three files to `get.ps1` and `get.sh` in place of the unpublished release (both still verify the SHA-256), and drives a real console: WSL2 install of Ubuntu or Debian, first-run user, `get.sh`, a second install, restore in Linux and `get.ps1 -Restore`. On x64 and ARM64 runners it also runs `get.ps1 -PowerShell` with real WinGet and checks that every tool is a native build and that a new `pwsh` loads SSC. See [Windows tests](../../tests/windows/README.md).
- **Release verification.** The tag trigger matches `v*`. The build enforces `vMAJOR.MINOR.PATCH` with no leading zeroes in multi-digit components, or a pre-release for testing, `vMAJOR.MINOR.PATCH-beta.N` or `-rc.N` (N from 1). It rebuilds the archive and compares bytes from the same commit, fails when a contributor-only file is in it (the agent configuration, `docs/HANDOFF.md`, `research/`: `export-ignore` in `.gitattributes`) or `wsl/first-run.sh` is missing, runs Gitleaks on the extracted files and runs the privacy test against the extracted payload. The workflow renders and syntax-checks `get.sh`, renders `get.ps1` (issues #6 and #38), pinning its version, the rendered `get.sh` and the archive, and checks the three pins, ASCII-only content and PowerShell syntax, then creates and verifies `SHA256SUMS` for the archive and both scripts. A failed gate stops the build before draft creation.
- **Publication boundary.** CI has read-only repository permissions. The release job has contents write access and checks that its checkout is the existing tag's commit before attaching the archive, both rendered bootstraps and checksums to a draft. A pre-release tag's draft is marked as a pre-release, so GitHub's latest release, which `ssc update` and the update notice use, never points at it. The maintainer publishes the draft after review. An explicit tag on manual dispatch takes the same build path and is the fallback when a tag push skips CI. A tagless dispatch stores the three files as workflow artifacts.
- **Installer handoff.** The published version-specific `get.sh` uses its embedded archive checksum before extracting or executing the payload. This ties the archive to the bootstrap from that release. Details for users are in [Installation](../INSTALLATION.md#review-the-installer-before-running-it).
- **Agent configuration.** A separate workflow checks the coding-agent instructions (`AGENTS.md`, `CLAUDE.md`) and skills against their APM sources and lockfile when those files change. `.gitattributes` marks them `export-ignore`, so the release archive leaves them out, and the workflow checks that too. It is not part of the release checks; the release build checks the archive boundary again. See [agent configuration](../DEVELOPMENT.md#agent-configuration).

See [CI workflow](../../.github/workflows/ci.yml), [release workflow](../../.github/workflows/release.yml), [macOS bootstrap workflow](../../.github/workflows/bootstrap-macos.yml), [Windows integration workflow](../../.github/workflows/windows-integration.yml), [privacy test](../../tests/test_privacy.py) and [startup smoke test](../../tests/startup_check.py). See [Development and releases](../DEVELOPMENT.md#continuous-integration-and-releases) for the maintainer's release steps.
