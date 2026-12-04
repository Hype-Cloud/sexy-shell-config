# Shell startup and command registration

[Architecture overview](../ARCHITECTURE.md)

The installer deploys SSC's managed Zsh files. Zsh loads `config/zprofile` as `~/.zprofile` for login shells and `config/zshrc` as `~/.zshrc` for interactive shells. `ssc-brew.zsh` supplies native Homebrew's environment on macOS and is shared by both entry points. The flow below follows an interactive load, including the phases where a user's definitions take precedence.

```mermaid
flowchart TD
    Start["Load managed zshrc"] --> Init["Set up platform environment and release unchanged SSC shortcuts"]
    Init --> Greeting["On a terminal, show enabled overview, tip and update notice"]
    Greeting --> Instant["Load Powerlevel10k instant-prompt cache if present"]
    Instant --> Integrations["Load available plugins, theme, prompt logo colors and tool integrations"]
    Integrations --> Import["Load eligible imported aliases"]
    Import --> Local["Source personal shell settings"]
    Local --> Register["Register SSC names that are still free"]
    Register --> Finish["Apply editor choice and load syntax highlighting"]
```

- **Startup output comes early.** Fastfetch, tips and the cached update notice run before the instant-prompt cache can redirect output. Tips that name shortcuts use an early availability estimate from current shell tables, local configuration text and saved collision names from the previous registration. Actual registration happens later. [Update notifications](update-notifications.md) describes the separate conditions for background checks.
- **Integrations load where available.** Oh My Zsh loads from the SSC data directory and its self-update is disabled. Powerlevel10k comes from native Homebrew on macOS and the pinned checkout on Linux. Right after `~/.p10k.zsh`, `_ssc_logo_apply` colors the prompt's OS logo from the `_ssc_logo_pairs` table, keyed by the `ID` in `/etc/os-release` (read with Zsh builtins), unless `~/.p10k.zsh` chose its own colors. Systems without an entry, such as macOS, `NO_COLOR` and `logo color off` keep the monochrome entry ([Prompt logo](../USAGE.md#prompt-logo)). SSC sources the user's `~/.zshrc.local` after integrations and imported aliases so their settings can take precedence. The explicit Nano setting and syntax highlighting are applied near the end.
- **Re-sourcing and restarting differ.** When the user sources `~/.zshrc` again, `_ssc_release` drops only unchanged SSC-owned shortcuts before names are reconsidered. A changed definition stays with the user. The `reload` command starts a new Zsh login shell with `exec zsh -l`.

## Command namespace

```mermaid
flowchart TD
    Entries["Main shortcuts and enabled extras"] --> Queue["_ssc_alias and _ssc_want queue candidates"]
    Queue --> Register["_ssc_register after personal settings"]
    Register --> Free{"Name available and no opt-out?"}
    Free -->|"Yes"| Define["Define and track SSC shortcut"]
    Free -->|"No"| Leave["Leave existing ownership or opt-out in effect"]
    Define -.->|"When an SSC namespace function is invoked"| Dispatch["_ssc_command handles the requested subcommand"]
```

`_ssc_command` is the dispatcher shared by the public `ssc` and `sexy-shell-config` functions. These names also go through registration. `_ssc_name` chooses an available suggested shortcut, then `ssc`, then `sexy-shell-config`, then the internal dispatcher. Convenience functions for SSC subcommands forward arguments and return status to the caller. Other shortcuts can invoke external tools directly.

The first candidate for a name wins within SSC's queue, which puts main candidates ahead of extras. Registration checks Zsh's own lookup tables and the user's `ssc_skip_shortcuts` list. The local-file compatibility hook also lets an `unalias` deactivate a pending SSC shortcut when there is no user-defined `unalias` function. The `ls` and `cd` integrations are the deliberate exceptions to collision-safe registration and can still be overridden by local settings.

See [config/zshrc](../../config/zshrc), [config/zprofile](../../config/zprofile), [ssc-brew.zsh](../../config/ssc-brew.zsh), [extras.zsh](../../config/extras.zsh), [shell tests](../../tests/test_shell.py) and [startup smoke test](../../tests/startup_check.py). See [contributor conventions](../DEVELOPMENT.md#commands-and-shortcuts) for adding names.
