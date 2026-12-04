# Alias import and conflict resolution

[Architecture overview](../ARCHITECTURE.md) · [Shell startup](shell-startup.md)

The installer can carry supported aliases from the configuration before SSC into a separate file. Import is a static planning step. Runtime name resolution happens later in Zsh after plugins, imported aliases and personal settings have had a chance to define names.

```mermaid
flowchart TD
    Start["Install or request alias import"] --> Existing{"Existing import file?"}
    Existing -->|"Yes"| Preserve["Leave file in place"]
    Existing -->|"No"| Source["Read pre-SSC zshrc or retained original"]
    Source --> Parse["alias_import.parse extracts literal aliases and skip reasons"]
    Parse --> Import{"Import accepted and eligible aliases found?"}
    Import -->|"No"| Skip["Keep settings and report as appropriate"]
    Import -->|"Yes"| Compare["Check candidate conflicts and apply import choices"]
    Compare --> Generate["Generate quoted definitions and comments"]
    Generate --> Write["Include private import file in installer transaction"]
    Write --> Load["Zsh checks ownership, file type and permissions before sourcing"]
    Preserve --> Load
```

- **Trust boundary.** `plan_alias_import` reads the existing `.zshrc` on first install or its saved original on a later import. `alias_import.parse` treats the input as text and accepts recognizable, top-level literal alias definitions. It skips conditional, computed, compound and otherwise ambiguous definitions. It accounts for later changes or removal it can detect. `import_file` emits safely quoted builtin alias definitions and comments, with reasons for skipped definitions.
- **Installer decisions.** A first interactive install can offer import when eligible aliases exist. An explicit `--import-aliases` permits import without a prompt. `ssc_names` compares candidate names and values against SSC's shortcut definitions and available Oh My Zsh source text, while `local_alias_names` checks the user's local file. When the user chooses SSC's version of a conflicting name, their own definition stays commented out. Candidates already present in `~/.zshrc.local` also stay commented out. Static checks guide import decisions, while live shell lookup governs shortcut registration.
- **Runtime precedence.** Zsh sources `~/.ssc-imported-aliases.zsh` after plugins only when it is a plain file owned by the user and protected from group and world writes. `~/.zshrc.local` loads next. The loader releases matching aliases before local `NAME()` function declarations so alias expansion cannot interfere with parsing them. SSC's queued shortcuts are registered last where their names remain free.
- **Recovery.** The configuration journal covers the generated file, and the managed manifest records the import decision and generated digest. Subsequent installs preserve an existing import file. `plan_alias_removal` removes the file on restore only when SSC created it and its content still matches the recorded digest. User edits survive.

See [alias_import.py](../../alias_import.py), [install.py](../../install.py), [config/zshrc](../../config/zshrc), [parser tests](../../tests/test_alias_import.py), [installer tests](../../tests/test_install.py) and [shell tests](../../tests/test_shell.py).
