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

- **VS Code.** Only on request: `ssc vscode` runs [`vscode_font.py`](../../vscode_font.py) from the retained installer on macOS and Linux, and `get.ps1 -VsCode` on Windows. Both scan VS Code's user `settings.json` as JSONC and add `terminal.integrated.fontFamily` as one line only where the key is missing; a font of the user's own, a Nerd Font, a duplicate or non-string key or an unreadable file is left alone. The record (`vscode-font.json` in the SSC data directory, field `vscode` in `windows.json`) is written before the file. `off` and a full restore put back the exact earlier bytes while the file still has the recorded SHA-256, otherwise remove only SSC's line while it has SSC's value. In WSL nothing changes: the desktop renders the terminal.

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

## Windows Terminal (draft, issue #6)

With WSL the terminal runs on Windows, so the Windows installer [`get.ps1`](../../get.ps1), not `terminal_setup.py`, handles its font and profile, after `get.sh` succeeded and only while SSC's state exists in the distribution. The same applies to PowerShell 7 on Windows once its profile is set up. Each part is a separate question.

```mermaid
flowchart TD
    Done["get.sh succeeded, SSC state present"] --> FontQ{"MesloLGS NF missing and the user agrees?"}
    FontQ -->|"Yes"| Archive["Download the release archive, check its pinned SHA-256, extract fonts with tar.exe"]
    Archive --> UserFonts["Copy missing faces to %LOCALAPPDATA%\Microsoft\Windows\Fonts and register them under HKCU"]
    FontQ -->|"No"| TermQ
    UserFonts --> TermQ{"Windows Terminal present and the user agrees?"}
    TermQ -->|"Yes"| Fragment["Write a fragment: profile with a stable GUID, wsl.exe command and the font"]
    Fragment --> Nudge["Touch settings.json's date so the Terminal reloads; its content is not changed"]
    UserFonts --> Record["windows.json lists added fonts and fragments"]
    Fragment --> Record
    Record --> Undo["get.ps1 -Restore removes exactly those"]
```

- **Fonts.** Per user, no administrator rights. Faces that already exist are skipped and not recorded, so `-Restore` never removes fonts SSC did not add. A face in use stays until Windows Terminal closes; `-Restore` then keeps it in the record and asks to run again.
- **Fragment.** One JSON file per environment (each distribution, and `powershell-7.json`, which starts `pwsh.exe -NoLogo`) in `%LOCALAPPDATA%\Microsoft\Windows Terminal\Fragments\Sexy Shell Config`. It sets only the font, keeps the Terminal's colors and is not made the default profile. Running SSC again rewrites the same file with the same GUID, through a temporary file that then takes its place. A fragment is SSC's only while `windows.json` lists it and it still has the content SSC wrote: a file that was there before SSC, even with the same content, or one changed since stays as it is.
- Adapted from Microsoft's WSL Comfort setup (see [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)). The Windows integration workflow checks files, registry values, the record and `-Restore`; whether Windows Terminal loads the fragment is not tested in CI.

The font is selected on the machine that runs the terminal app. With WSL or SSH that can be a different machine or OS from the shell. See [Fonts and terminals](../USAGE.md#fonts-and-terminals) for user setup.

See [get.sh](../../get.sh), [get.ps1](../../get.ps1), [install.py](../../install.py), [terminal_setup.py](../../terminal_setup.py), [AppleScript](../../macos/terminal-font.applescript), [terminal tests](../../tests/test_terminal_setup.py) and [Windows tests](../../tests/windows/).

## Explicit Windows default selection from WSL

```mermaid
flowchart TD
    WSL["WSL default-shell helper"] --> Verify["Current Windows account: version and local installer digest"]
    Verify --> Lifecycle["Verified get.ps1 -DefaultShell"]
    Native["Native PowerShell default-shell"] --> Lifecycle
    Lifecycle --> Setting["Existing targeted defaultProfile write or restore"]
```

The WSL helper starts native PowerShell only on explicit invocation. It loads
no profile, downloads nothing and reuses the installed Windows lifecycle.
The recovery record is resolved under the native Windows account's application
data directory; bytes are hashed before the same in-memory bytes execute.
Missing interop or recovery fails with native guidance. Linux `--login` stays
on the Unix path. This adds no second settings editor. Independent WSL target
discovery and the complete registration-identity contract remain #94 work.
