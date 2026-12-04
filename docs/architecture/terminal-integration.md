# Terminal integration

[Architecture overview](../ARCHITECTURE.md)

On macOS, `get.sh` selects font and terminal integration options for the initial setup path. It requests Apple Terminal profile management when run from Apple Terminal and font installation in other terminals. It can configure an existing iTerm2 or offer the native Homebrew cask when iTerm2 is missing. A local installer can request these options explicitly.

```mermaid
flowchart TD
    Installer["install.py"] -->|"macOS options"| Setup["terminal_setup.py"]
    Setup --> Fonts["install_fonts"]
    Fonts -->|"Copy missing bundled fonts"| Library["User Library/Fonts"]
    Fonts -->|"Record new files and checksums"| Inventory["Cleanup inventory"]
    Setup --> Plan["font_plan"]
    Plan -->|"Read profile names and fonts"| Script["terminal-font.applescript via osascript"]
    Plan -->|"Propose file and profile changes"| Journal["Installer configuration journal"]
    Installer -->|"Apply or roll back journaled font changes"| Script
    Script -->|"Read and write with Automation permission"| Apple["Apple Terminal profiles"]
    Setup --> Profile["iTerm2 profile setup and removal"]
    Profile -->|"Write or remove"| Dynamic["Dynamic Profile JSON"]
    App["iTerm2"] -->|"Load"| Dynamic
    Profile -->|"Read or set default profile GUID"| Preferences["macOS defaults and plutil"]
```

- **Fonts.** `install_fonts` copies the bundled MesloLGS NF faces into `~/Library/Fonts`. It reuses identical files and rejects a conflicting file with the same name before copying. The inventory stores checksums for new copies so [cleanup](cleanup.md) can test whether they still match.
- **Apple Terminal.** `font_plan` deduplicates the default and startup profiles, reads them through AppleScript and proposes saving the original font per changed profile in `terminal-fonts.json` as part of the installer transaction. `set_profile_font` retries while macOS registers the font. Automation denial can stop profile planning before the shell write begins. If profile application fails during the transaction, the installer attempts to roll back shell files and any applicable profile changes. With Apple Terminal management enabled on restore, SSC restores only profiles still using its font.
- **iTerm2.** `setup_iterm2_profile` writes one Dynamic Profile, inheriting the prior default by name when available, and saves the previous default GUID in `iterm2-profile.json`. It changes the default only when iTerm2 is stopped, or leaves the existing SSC default in place. When iTerm2 is running with a different default, the user selects the profile. With a saved setup record, restore removes the profile file if it still contains the SSC GUID. It attempts to reset the default only if it still points to SSC. If iTerm2 is running and SSC is still the default, restore reports the manual step. These profile operations follow the configuration transaction and report errors independently of it.

## iTerm2 restore decisions

```mermaid
flowchart TD
    Start["Restore iTerm2 integration"] --> Saved{"Saved setup record?"}
    Saved -->|"No"| End["Return without changing iTerm2"]
    Saved -->|"Yes"| Remove["Remove the Dynamic Profile file if it contains the SSC GUID"]
    Remove --> Current{"Is SSC still the default?"}
    Current -->|"No"| Done["Clear the setup record"]
    Current -->|"Yes"| Running{"Is iTerm2 running?"}
    Running -->|"No"| Restore["Restore the saved GUID or clear the preference"]
    Restore --> Done
    Running -->|"Yes"| Manual["Clear the setup record and report manual selection"]
```

The font is selected on the machine that runs the terminal app. With WSL or SSH that can be a different machine or OS from the shell. See [Fonts and terminals](../USAGE.md#fonts-and-terminals) for user setup.

See [get.sh](../../get.sh), [install.py](../../install.py), [terminal_setup.py](../../terminal_setup.py), [AppleScript](../../macos/terminal-font.applescript) and [terminal tests](../../tests/test_terminal_setup.py).
