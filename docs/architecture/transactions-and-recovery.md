# Installation, update and recovery

[Architecture overview](../ARCHITECTURE.md)

The installer uses three kinds of recovery data. [`install.py`](../../install.py) maintains all three during write operations under the installer lock for the selected SSC data directory.

| Data | Purpose |
| --- | --- |
| `state.json` and `original/` | The manifest records managed digests and whether a pre-SSC file existed. The originals retain its bytes and permissions for a later `restore`. |
| `~/SSC Backups/` | Timestamped copies for returning manually to a point before a particular operation. Each contains the managed files that existed, selected SSC settings and a permissions manifest. |
| `write-in-progress` | A pending transaction journal. It holds each path's before image and intended after fingerprint, Apple Terminal profile font changes, checkout replacements (name, the three folders, the commit before and after) and a reference to the timestamped backup. It is the input to automatic rollback and explicit `recover`. |

## Applying configuration

```mermaid
sequenceDiagram
    participant E as Entry point
    participant I as install.py
    participant D as Dependencies
    participant H as Managed files and Terminal
    E->>I: Install, update or restore
    I->>I: Acquire write lock and check for a pending journal
    I->>I: Build plan for this write operation
    I->>I: Back up configuration when required
    opt Install or update with dependencies enabled
        I->>D: Prepare tools and optional iTerm2
        I->>D: Stage and check a pinned checkout that replaces an earlier one
    end
    opt Apple Terminal management requested
        I->>H: Prepare font plan before journaled writes
    end
    opt Plan has configuration changes
        I->>I: Ensure backup exists and write journal
        opt A staged checkout
            I->>D: Recheck the old checkout, keep it aside and move the staged one in
        end
        loop Planned files and Apple Terminal profiles
            I->>H: Recheck before value and apply change
        end
        alt All planned writes succeed
            I->>I: Remove journal to commit, then the old checkout
        else Write fails or cancellation is caught
            break Abort this operation
                opt Journal exists
                    I->>H: Attempt rollback using the journal
                end
                I-->>E: Return failure or cancellation
            end
        end
    end
    opt macOS with iTerm2 profile work
        I->>H: Apply or remove iTerm2 profile after transaction
    end
    I-->>E: Report outcome
```

- `build_plan` stops on local edits to managed files. `restore --yes` can back up those edits and proceed with restoring originals. The plan rejects symlinked managed targets and their parent directories under the home directory. Normal file writes use a temporary file and atomic replacement for each target.
- The journal covers the planned managed-file writes, including the manifest and original copies when affected, optional Apple Terminal profile fonts and, with the PowerShell 7 target on macOS and Linux, SSC's PowerShell files, the block in PowerShell's profile and `powershell.json`. Replacing a pinned checkout is in the journal too (below). Packages, a checkout fetched where none was, installed font files, the inventory and iTerm2 integration have their own lifecycles and can remain after a failed run. The installer skips the journal when there are no planned file or profile changes.
## Replacing a pinned checkout

SSC's own checkouts (Oh My Zsh; Powerlevel10k and the legacy fzf integration on Linux) are pinned by commit in `dependencies.json`. When a release pins another commit, `install_pinned` replaces a checkout only when all of these hold (issue #76):

- it is a real folder at `oh-my-zsh`, `powerlevel10k` or `fzf-legacy` in SSC's data folder, with HEAD detached at a commit the manifest lists in `replaces`;
- `.git/FETCH_HEAD` names that commit and the manifest's source, as SSC's single-commit fetch leaves it;
- it has no branch, tag, stash or remote;
- `git status` shows no change, no untracked file and no ignored file, except what the project writes itself (Oh My Zsh's `cache/` and `log/`).

Anything else is the user's, also files Git ignores, such as Oh My Zsh's `custom/`. The installer stops before the configuration transaction, names the reason and leaves the folder byte for byte. It never resets, cleans or adopts a folder. A checkout already at the pin stays as it is, as before.

```mermaid
stateDiagram-v2
    [*] --> Staged: fetch the pin into .ssc-staged-NAME, check HEAD, the file zshrc reads and zsh -n
    Staged --> Journaled: journal names the three folders and both commits
    Journaled --> Swapped: recheck the old one, rename it to .ssc-previous-NAME, rename staged into place
    Swapped --> Committed: configuration files written, journal removed
    Committed --> [*]: .ssc-previous-NAME removed
    Staged --> [*]: download or check fails, staged copy removed, old one untouched
    Journaled --> RolledBack: failure or recover
    Swapped --> RolledBack: failure or recover
    RolledBack --> [*]: old checkout back in place, staged and new copies removed
```

- **Same file system.** The staged and kept copies sit next to the checkout, so the swap is two renames. The old copy stays until the journal is gone.
- **Rollback and `recover`** use only the renamed folders and `.git/HEAD`. They need no network, no Git, and no readable manifest. A step that was not reached is skipped. A folder that is at neither commit any more is listed for manual review, and the journal stays.
- **Leftovers.** Under the lock with no pending journal, a staged copy left by a stopped run is removed. A kept copy is removed, or moved back where the checkout is missing.
- **Restore** still waits for `recover` while a journal is pending. Apart from settling leftovers as above, it leaves the checkouts as they are.
- **Native packages** (Homebrew, APT, WinGet) are not part of this: SSC does not roll them back.
- **Older installers.** v1.1.0's `recover` would ignore the checkout part of a journal. The release's own installer is the one `ssc-restore` runs, and the next run settles the folders as above.

## Release bootstrap handoff

[`get.sh`](../../get.sh) downloads, verifies and extracts the release in a unique folder inside the SSC data directory and runs that copy's `install.py` with `--keep-installer`. Under the same lock as the configuration transaction, `install.py` first settles a swap that an earlier run left unfinished, then makes the verified copy the retained installer. Concurrent runs in one home therefore take turns, and no second lock is involved. The version file always names the retained copy (each copy carries its version in `.ssc-version`).

```mermaid
sequenceDiagram
    participant B as get.sh
    participant I as install.py (verified copy)
    participant S as SSC data directory
    B->>B: Download, verify and extract into download.XXXXXX
    B->>I: Run with --keep-installer VERSION
    I->>S: Acquire the write lock
    opt installer.previous was left by a stopped run
        alt installer is missing
            I->>S: Rename installer.previous to installer
        else version file names the installer copy
            I->>S: Discard installer.previous
        else installer copy wrote the state (journal pending, or state.json changed since it took over)
            I->>S: Discard installer.previous, name the copy in the version file once no journal is pending
        else
            I->>S: Discard installer, rename installer.previous back
        end
    end
    I->>S: Record state.json's SHA-256 in the verified copy
    I->>S: Rename installer to installer.previous
    I->>S: Rename the verified copy to installer
    I->>I: Configuration transaction (below)
    alt Run succeeds
        opt Install or update
            I->>S: Write the version file
        end
        I->>S: Discard installer.previous
    else Run fails, is canceled or stops with an error
        I->>S: Discard the new copy, rename installer.previous back
    end
    I->>S: Release the lock
```

- A copy is discarded by renaming it to a unique `installer.discard-*` name before deleting it, so a stop never leaves half a copy under a name SSC reads. A later run removes leftover discard folders.
- After a stop between the two renames only `installer.previous` exists. `ssc restore`, `ssc update` with options and `ssc touch-id` use it until the next installer run puts it back.
- The retained copy and the configuration state must agree: the copy that wrote `state.json` is the one that can read and restore it. When it takes over, the verified copy records `state.json`'s SHA-256 (`.ssc-state-before`). A stop after its configuration transaction but before the version file is written therefore keeps the new copy: `state.json` differs from that record. A pending recovery journal also keeps it, because only the copy that wrote the journal is sure to know every path in it. If neither applies, the state is unchanged and the previous copy, which matches it, comes back. This follows the state comparison of chezmoi (last-written versus actual) inside SSC's existing lock and journal, with no new transaction framework.
- The stop points are exercised in `tests/test_get.py`: between the renames, after them, after the configuration transaction, and after the version file. Also covered are two updates racing in one home and an offline `ssc-restore` after a stop.
- Copies kept by v1.0.x and v1.1.x carry no `.ssc-version`, so an unfinished swap they left is settled in favor of their previous copy.

## Recovering an interrupted operation

```mermaid
flowchart TD
    Start["Installer starts or recover is requested"] --> Pending{"Pending journal?"}
    Pending -->|"No"| Normal["Continue normal operation or report no recovery needed"]
    Pending -->|"Yes"| Consent{"Explicit recover or consent from an interactive non-dry run?"}
    Consent -->|"No"| Block["Leave journal and stop this attempt"]
    Consent -->|"Yes"| Check["Validate recorded paths and compare file snapshots"]
    Check --> Dry{"Dry run?"}
    Dry -->|"Yes"| Report["Report file repairs and conflicts and list profile checks"]
    Dry -->|"No"| Repair["Repair matching files and then check and repair profile fonts"]
    Repair --> Conflict{"Conflicts or repair failure?"}
    Conflict -->|"Yes"| Review["Keep journal for recovery or manual review"]
    Conflict -->|"No"| Done["Clear journal and end recovery"]
```

`recover_transaction` leaves values already at their before image alone. A value that matches neither image is left for manual review. Other matching changes can still be repaired. The journal's allowed paths constrain file recovery. A recovery dry run lists Apple Terminal profiles to check. It compares current font values only during a live recovery. On restart, a pending journal blocks a new write. After accepting the interactive recovery offer, rerun the installer to start a new operation.

## What restore leaves alone

`restore` works on the shell configuration in one home directory. Two optional parts have their own lifecycle and their own undo:

```mermaid
flowchart TD
    Restore["ssc restore or get.sh option 2"] --> Config["Managed files and originals, via the journal"]
    Restore -->|"Only as SSC wrote them; otherwise left and kept in powershell.json"| UnixPwsh["PowerShell 7 block and SSC's files (macOS and Linux)"]
    Restore --> Note{"Touch ID line added by SSC?"}
    Note -->|"Yes (macOS)"| Keep["Leave it on and print the touch_id.sh off command"]
    Note -->|"No"| Done["Report the restore"]
    Keep --> Done
    WinRestore["get.ps1 -Restore (Windows)"] --> WinParts["Recorded fonts, Terminal fragments, PowerShell profile block and files, pending RunOnce value"]
    WinRestore -.->|"Listed with winget uninstall, not removed"| Packages["WinGet packages SSC installed"]
    WinRestore -.->|"Never"| WSL["WSL, distributions and Linux files"]
    Off["ssc touch-id off"] --> PAM["SSC's marked line in /etc/pam.d/sudo_local"]
```

- **Touch ID for sudo** is a system setting for every account on the Mac. [`touch_id.sh`](../../touch_id.sh) writes it with `sudo install -S` and reads it back; it is not part of the configuration journal, and `restore` names it instead of removing it. `ssc touch-id off` removes only SSC's marked line.
- **Windows parts** of the Windows bootstrap live outside WSL. After a restore or a cancel inside Linux, `get.sh` tells `get.ps1` so and no Windows parts are offered for that distribution. `get.ps1 -Restore` removes only what its record lists, only while each font or fragment is still what SSC wrote (a later edit stays, and is named), and a dry run changes nothing, a pending continuation included. It takes SSC's block out of PowerShell 7's profile (the rest of the file is unchanged, and the backup from the installation stays), removes SSC's profile files but not `profile.local.ps1`, and lists the WinGet packages SSC installed with the commands to remove them; it removes no package itself.

`restore` returns the recorded managed configuration to its pre-SSC state and can run from the retained installer offline. `recover` instead undoes the interrupted operation. The user's `~/.zshrc.local` stays in place. See [Terminal integration](terminal-integration.md) for profile recovery and [Cleanup](cleanup.md) for post-restore instructions.

See [install.py](../../install.py), [touch_id.sh](../../touch_id.sh), [get.ps1](../../get.ps1), [installer tests](../../tests/test_install.py), [Touch ID tests](../../tests/test_touch_id.py), [Windows tests](../../tests/windows/), [release bootstrap tests](../../tests/test_get.py) and [terminal tests](../../tests/test_terminal_setup.py).
