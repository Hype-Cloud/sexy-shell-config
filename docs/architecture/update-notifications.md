# Update notifications

[Architecture overview](../ARCHITECTURE.md)

The notifier in `config/zshrc` reads its local cache at startup and schedules a detached check when due. It never installs an update. A plain `ssc update` is the separate, explicit path that runs the latest release bootstrap. It never steps back: when the installed version is newer than that release (a pre-release installed for testing), it says so and runs nothing.

```mermaid
sequenceDiagram
    participant Z as Zsh startup or manual command
    participant C as Local update cache
    participant W as Detached check
    participant G as GitHub
    alt Interactive terminal outside SSH
        Z->>C: Read version, preferences and cached result
        Note over Z,C: Show a valid newer, undismissed tag when notices are on
        opt Automatic check is due
            Z-)W: Start quietly and continue startup
            W->>C: Validate cache directory, acquire lock and recheck due status
            opt Lock acquired and still due
                W->>G: Request latest release redirect
                alt Valid tag returned
                    W->>C: Save latest tag and clear failure count
                else Request or validation fails
                    W->>C: Save failure count and keep prior tag
                end
            end
        end
    else User runs ssc update check
        Z->>G: Request latest release redirect immediately
        G-->>Z: Release redirect or error
        alt Valid tag returned
            Z->>C: Attempt to save the tag and reset the failure count
            Note over Z: Report the available version or current status
        else Request or validation fails
            Note over Z: Report the error without changing the cache
        end
    end
```

| Local state | Role |
| --- | --- |
| `version` | `get.sh` records the successful release install or update. The notifier compares validated version components numerically. The installed version may also be a pre-release (`vX.Y.Z-beta.N` or `-rc.N`), which sorts before its release, beta before rc. A fresh checkout install lacks a comparable release version. |
| `updates/latest` | Last valid tag saved by either check path. It can be shown at the next eligible startup. |
| `updates/checked` | The file's modification time tracks the last recorded check. Its contents hold the consecutive automatic failure count. The interval is 24 hours after success, then 48, 96 and 168 hours after failures. A symlink or non-file in its place blocks automatic checks. |
| `updates/dismissed` | Suppresses one tag. `dismiss` prefers the tag this shell displayed, even if the cache has advanced. |
| `updates/notify-off` | Suppresses both notices and automatic requests. A check re-evaluates this setting under the lock before requesting GitHub. An in-flight request can finish and save its result. |

`_ssc_update_check_auto` uses a directory lock with stale-lock recovery after ten minutes. `_ssc_update_folder` requires a real directory owned by the user and writable only by that user. Cache writes replace individual files using unique temporary files. `_ssc_update_fetch` asks GitHub's HTTPS latest-release endpoint for its redirect, discards the body, leaves the redirect unfollowed, disables the user's curl configuration and limits the request to ten seconds. It accepts a redirect only to this repository's release-tag path with a valid stable tag. The request carries no SSC install version or host metadata.

Non-interactive shells, sessions without terminal output and SSH sessions skip the startup notice and automatic check. `ssc update check` works from SSH and with notices disabled. It reports the latest tag even when the local release version is unknown, and reports request failures directly. The default automatic path uses local reads when a check is not due.

See [config/zshrc](../../config/zshrc), [get.sh](../../get.sh), [shell tests with fake curl](../../tests/test_shell.py) and [user commands](../USAGE.md#update-notices).
