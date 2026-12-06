# CI and release lifecycle

[Architecture overview](../ARCHITECTURE.md)

Branch pushes and pull requests run the shared CI workflow. Release builds reuse that workflow and proceed only after its checks pass. The separate macOS bootstrap workflow is manual and exercises `get.sh` on an Apple Silicon runner after moving Homebrew aside.

```mermaid
flowchart TD
    Branch["Branch push or pull request"] --> CI["Shared macOS and Linux CI"]
    CI --> Result["Report checks"]
    Release["Tag push or manual Release dispatch"] --> Verify["Run shared CI at the selected ref"]
    Verify --> Checked{"Shared CI passed?"}
    Checked -->|"No"| Stop["Stop before packaging"]
    Checked -->|"Yes"| Archive["Validate version and build git archive"]
    Archive --> Scan["Scan extracted files and compare rebuilt bytes"]
    Scan --> Render["Inject version and archive SHA-256 into get.sh"]
    Render --> Sums["Generate and verify SHA256SUMS"]
    Sums --> Mode{"Build mode?"}
    Mode -->|"Manual dispatch without tag"| Artifact["Upload v0.0.0 test artifact"]
    Mode -->|"Tag push or dispatch with tag"| Draft["Verify tagged commit and create draft release"]
    Draft --> Review["Maintainer reviews and publishes manually"]
```

- **CI.** The macOS job checks Bash, Zsh and AppleScript syntax, scans Git history with Gitleaks and runs the Python suite. macOS and the Ubuntu/Debian jobs also exercise installation, startup and restore in temporary homes. The macOS job checks native tool architecture and exercises iTerm2 preference setup and restore.
- **Release verification.** The tag trigger matches `v*`. The build enforces `vMAJOR.MINOR.PATCH` with no leading zeroes in multi-digit components. It rebuilds the archive and compares bytes from the same commit, runs Gitleaks on the extracted files and runs the privacy test against the extracted payload. The workflow renders and syntax-checks `get.sh`, then creates and verifies `SHA256SUMS` for the archive and script. A failed gate stops the build before draft creation.
- **Publication boundary.** CI has read-only repository permissions. The release job has contents write access and checks that its checkout is the existing tag's commit before attaching the archive, rendered bootstrap and checksums to a draft. The maintainer publishes the draft after review. An explicit tag on manual dispatch takes the same build path and is the fallback when a tag push skips CI. A tagless dispatch stores the three files as workflow artifacts.
- **Installer handoff.** The published version-specific `get.sh` uses its embedded archive checksum before extracting or executing the payload. This ties the archive to the bootstrap from that release. Details for users are in [Installation](../INSTALLATION.md#review-the-installer-before-running-it).
- **Agent configuration.** A separate workflow checks the coding-agent instructions (`AGENTS.md`, `CLAUDE.md`) and skills against their APM sources and lockfile when those files change. `.gitattributes` marks them `export-ignore`, so the release archive leaves them out, and the workflow checks that too. It is not part of the release checks. See [agent configuration](../DEVELOPMENT.md#agent-configuration).

See [CI workflow](../../.github/workflows/ci.yml), [release workflow](../../.github/workflows/release.yml), [macOS bootstrap workflow](../../.github/workflows/bootstrap-macos.yml), [privacy test](../../tests/test_privacy.py) and [startup smoke test](../../tests/startup_check.py). See [Development and releases](../DEVELOPMENT.md#continuous-integration-and-releases) for the maintainer's release steps.
