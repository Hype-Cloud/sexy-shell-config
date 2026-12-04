# Cleanup and dependency protection

[Architecture overview](../ARCHITECTURE.md)

`cleanup.py` records components SSC added and turns those records into optional instructions after shell restore. Its adapter methods are a shared contract implemented by ordinary Python classes. The inventory is JSON and the policy and formatting functions live at module level.

```mermaid
classDiagram
    direction TB
    class Cleanup {
        <<module>>
        record(data, channel, names)
        load(data)
        adapters(records, home)
        summary(records, available)
        render(inventory, data, home)
    }
    class Inventory {
        <<JSON>>
        version
        complete
        components
    }
    class Adapter {
        <<interface>>
        supported()
        present(names)
        kept(names)
        command(names)
    }
    class Apt {
        removes(names)
    }
    class BrewFormulae {
        installed()
        resolve(name)
    }
    class BrewCasks
    class Files {
        path(name)
    }
    Cleanup ..> Inventory : reads and writes
    Cleanup ..> Adapter : selects by channel
    Adapter <|.. Apt
    Adapter <|.. BrewFormulae
    Adapter <|.. BrewCasks
    Adapter <|.. Files
```

**Recording.** The installer records named components absent before an install step and present afterwards. Package steps can record partial success. `get.sh` hands off the prerequisites it added via `--installed-by-get`, so a bootstrap that stops before Python handoff leaves those additions untracked. When package installation sees that a recorded package has gone away, it drops the record. An inventory started for an older installation is incomplete and covers recorded additions only. The inventory is a record of what SSC installed at the time, so it cannot identify a user's later reinstall between SSC runs.

## From inventory to optional commands

The restore report groups inventory entries by installation channel. The flow below follows one supported adapter group. A missing or unreadable inventory yields no commands.

```mermaid
flowchart TD
    Start["Recorded group for a supported adapter"] --> Present{"Can the adapter confirm presence?"}
    Present -->|"Check failed"| Unknown["Report unchecked group without a command"]
    Present -->|"None remain"| Skip["Skip group"]
    Present -->|"Components remain"| Protect["Exclude protected names and dependency users"]
    Protect --> Candidate{"Safe command for the remaining names?"}
    Candidate -->|"Yes"| Print["Print shell-quoted command for the user"]
    Candidate -->|"No"| Report["Report components and why they stay"]
```

**Protection.** `summary` groups records by channel and checks what is present on the current system. It protects Zsh, the installer Python and, on APT, `ca-certificates`, which other programs need for secure connections although APT often lists it only as recommended. `Apt` simulates removals and offers a group only when the simulation removes exactly that group and proposes no installs. `BrewFormulae` reads installed formula metadata and checks runtime dependencies. `Files` checks the expected font path and its recorded SHA-256. An unsupported or unrecognized channel yields no command. A channel whose presence check cannot complete reports that limitation.

**Output.** `render` shell-quotes the command arguments and prints them for the user to run if desired. iTerm2 has a separate cask command. Homebrew itself and Apple's Command Line Tools get guidance only. The adapters run read-only queries and simulations, and shell restore can complete even if the inventory or its report cannot be read. For the adapter extension contract, see [Development and releases](../DEVELOPMENT.md#what-ssc-installed-and-removal-commands-issue-16).

See [cleanup.py](../../cleanup.py), [install.py](../../install.py), [terminal_setup.py](../../terminal_setup.py) and [cleanup tests](../../tests/test_cleanup.py).
