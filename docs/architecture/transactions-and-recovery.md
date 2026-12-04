# Installation, update and recovery

[Architecture overview](../ARCHITECTURE.md)

The installer uses three kinds of recovery data. [`install.py`](../../install.py) maintains all three under the installer lock for the selected SSC data directory.

| Data | Purpose |
| --- | --- |
| `state.json` and `original/` | The manifest records managed digests and whether a pre-SSC file existed. The originals retain its bytes and permissions for a later `restore`. |
| `~/SSC Backups/` | Timestamped copies for returning manually to a point before a particular operation. Each contains the managed files that existed, selected SSC settings and a permissions manifest. |
| `write-in-progress` | A pending transaction journal. It holds each path's before image and intended after fingerprint, plus Apple Terminal profile font changes and a reference to the timestamped backup. It is the input to automatic rollback and explicit `recover`. |

## Applying configuration

```mermaid
sequenceDiagram
    participant E as Entry point
    participant I as install.py
    participant D as Dependencies
    participant H as Managed files and Terminal
    E->>I: Install, update or restore
    I->>I: Lock, check for pending journal and build plan
    I->>I: Back up configuration when required
    opt Install or update with dependencies enabled
        I->>D: Prepare tools and optional iTerm2
    end
    opt Plan has configuration changes
        I->>I: Ensure backup exists and write journal
        loop Planned files and Apple Terminal profiles
            I->>H: Recheck before value and apply change
        end
        alt All planned writes succeed
            I->>I: Remove journal to commit
        else Write fails or cancellation is caught
            I->>H: Roll back using the journal
        end
    end
    opt macOS with iTerm2 profile work
        I->>H: Apply or remove iTerm2 profile after transaction
    end
    I-->>E: Report outcome
```

- `build_plan` stops on local edits to managed files. `restore --yes` can back up those edits and proceed with restoring originals. The plan rejects symlinked managed targets and their parent directories under the home directory. Normal file writes use a temporary file and atomic replacement for each target.
- The journal covers the planned managed-file writes, including the manifest and original copies when affected, and optional Apple Terminal profile fonts. Packages, upstream checkouts, installed font files, the inventory and iTerm2 integration have their own lifecycles and can remain after a failed run. The installer skips the journal when there are no planned file or profile changes.
- The release bootstrap swaps in a retained installer before invoking Python. On a returned failure it puts back the previous installer if one existed. It records the new release version after a successful install or update. That swap and version write belong to [`get.sh`](../../get.sh) outside the Python transaction.

## Recovering an interrupted operation

```mermaid
flowchart TD
    Start["Installer starts or recover is requested"] --> Pending{"Pending journal?"}
    Pending -->|"No"| Normal["Continue normal operation or report no recovery needed"]
    Pending -->|"Yes"| Consent{"Explicit recover or interactive consent?"}
    Consent -->|"No"| Block["Leave journal and stop this attempt"]
    Consent -->|"Yes"| Check["Validate recorded paths and compare current, before and after values"]
    Check --> Dry{"Dry run?"}
    Dry -->|"Yes"| Report["Report planned repairs and any file conflicts"]
    Dry -->|"No"| Repair["Repair values still matching the interrupted write"]
    Repair --> Conflict{"Conflicts or repair failure?"}
    Conflict -->|"Yes"| Review["Keep journal for recovery or manual review"]
    Conflict -->|"No"| Done["Clear journal and end recovery"]
```

`recover_transaction` leaves values already at their before image alone. A value that matches neither image is left for manual review. Other matching changes can still be repaired. The journal's allowed paths constrain file recovery. On restart, a pending journal blocks a new write. After accepting the interactive recovery offer, rerun the installer to start a new operation.

`restore` returns the recorded managed configuration to its pre-SSC state and can run from the retained installer offline. `recover` instead undoes the interrupted operation. The user's `~/.zshrc.local` stays in place. See [Terminal integration](terminal-integration.md) for profile recovery and [Cleanup](cleanup.md) for post-restore instructions.

See [install.py](../../install.py), [installer tests](../../tests/test_install.py), [release bootstrap tests](../../tests/test_get.py) and [terminal tests](../../tests/test_terminal_setup.py).
