# Alias import and conflict resolution

[Architecture overview](../ARCHITECTURE.md) · [Shell startup](shell-startup.md)

The installer can carry supported aliases from the configuration before SSC into a separate file. Import is a static planning step. Runtime name resolution happens later in Zsh after plugins, imported aliases and personal settings have had a chance to define names.

```mermaid
flowchart TD
    Start["Install or request alias import"] --> Existing{"Remembered decision with no new flag, or existing import file?"}
    Existing -->|"Yes"| Preserve["Keep existing import state or file"]
    Existing -->|"No"| Source["Read pre-SSC zshrc or retained original"]
    Source --> Parse["Parse literal aliases and record skip reasons"]
    Parse --> Candidates{"Eligible aliases and no explicit opt-out?"}
    Candidates -->|"No"| Skip["Leave without writing an import file"]
    Candidates -->|"Yes"| Compare["Check conflicts with SSC, available plugins and local settings"]
    Compare --> Import{"Explicit import or accepted first-install prompt?"}
    Import -->|"No"| Skip
    Import -->|"Cancel"| Stop["Cancel installation"]
    Import -->|"Yes"| Generate["Plan a private file with quoted aliases and comments"]
    Generate -->|"Outside dry run"| Write["Write in installer transaction"]
    Write -.->|"On a later Zsh load"| Load["Source only an eligible import file"]
    Preserve -.->|"On a later Zsh load"| Load
```

- **Trust boundary.** `plan_alias_import` reads the existing `.zshrc` on first install or its saved original on a later import. `alias_import.parse` treats the input as text and accepts recognizable, top-level literal alias definitions. It skips conditional, computed, compound and otherwise ambiguous definitions. It accounts for later changes or removal it can detect. `import_file` emits safely quoted builtin alias definitions and comments, with reasons for skipped definitions.
- **Installer decisions.** A first interactive install can offer import when eligible aliases exist. A dry run only previews the decision or write. An explicit `--import-aliases` permits import without a prompt. `ssc_names` compares candidate names and values against SSC's shortcut definitions and available Oh My Zsh source text, while `local_alias_names` checks the user's local file. When the user chooses SSC's version of a conflicting name, their own definition stays commented out. Candidates already present in `~/.zshrc.local` also stay commented out. Static checks guide import decisions, while live shell lookup governs shortcut registration.
- **Runtime precedence.** Zsh sources `~/.ssc-imported-aliases.zsh` after plugins only when it is a plain file owned by the user and protected from group and world writes. `~/.zshrc.local` loads next. The loader releases matching aliases before local `NAME()` function declarations so alias expansion cannot interfere with parsing them. SSC's queued shortcuts are registered last where their names remain free.
- **Recovery.** The configuration journal covers the generated file, and the managed manifest records the import decision and generated digest. Subsequent installs preserve an existing import file. `plan_alias_removal` removes the file on restore only when SSC created it and its content still matches the recorded digest. User edits survive.

See [alias_import.py](../../alias_import.py), [install.py](../../install.py), [config/zshrc](../../config/zshrc), [parser tests](../../tests/test_alias_import.py), [installer tests](../../tests/test_install.py) and [shell tests](../../tests/test_shell.py).
