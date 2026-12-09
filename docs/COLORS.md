# Semantic colors

SSC's own output colors text by what it means, never by taste: a reader learns
once that pink starts a section, gray explains, teal is something to type,
green worked, orange needs attention and red failed, and that holds in every
installer, profile, tip, status line, restore and error message (#109).

Every first-party message uses one of the roles below. A new message picks the
role that matches its meaning; it never picks a color. A new role needs a
reason that no role here covers, a row in this table and the matching code,
in the same change. `tests/test_colors.py` reads the table and fails when code
uses a color that is not listed for its platform.

## Roles

On macOS, Linux and WSL, and in SSC's PowerShell 7 profile, the roles are
256-color shades with about 4.5:1 contrast on white and on black (bold basic
cyan and yellow turn bright and unreadable on a light background). The Windows
installer (`get.ps1`) also runs in Windows PowerShell 5.1 and its console, so
it uses the console's named colors, which follow the terminal's color scheme.

| Role | Meaning | ANSI (256-color) | Windows installer | Where |
| --- | --- | --- | --- | --- |
| title | The product's name and a section or step heading | `1;38;5;163` | `Magenta` | get.sh `S_HEAD`, install.py `heading`, tips title, PowerShell `title` |
| tip | The startup tip's label, the title's pink | `1;38;5;163` | - | tips and PowerShell `tip` |
| group | A group inside a list (Keyboard shortcuts, Aliases) | `1;38;5;98` | - | tips and PowerShell `head` |
| step | Work starting now (Installing..., Configuring...) | - | `Cyan` | get.ps1 progress |
| command | A command or key to type | `1;38;5;30` | `Cyan` | get.sh `S_CMD`, install.py next step, tips and PowerShell `key` |
| name | A command's name in a list or a tip | `38;5;30` | - | tips and PowerShell `name` |
| secondary | Explanations, hints, details, what a command runs | `38;5;243` | `DarkGray` | get.sh `S_DIM`, install.py hints, tips `dim` and alias values |
| success | Something finished as asked | `38;5;28` | `Green` | get.sh `S_OK`, get.ps1 results |
| warning | Not done, skipped, left in place, or needs the reader | `1;38;5;130` | `Yellow` | get.sh `S_WARN`, get.ps1 problems, invalid answers |
| error | A failure: SSC stopped or a step failed | `1;31` | `Red` | get.sh `S_RED`, get.ps1 errors |
| plain | Everything else, and descriptions in lists | terminal default | default | |

The Windows console has 16 colors, so `step` and `command` share `Cyan` there,
and the profile-only roles have no installer color. Bold (`1`) alone marks the
key sentence of a block (get.sh `S_BOLD`, install.py "Run this command").

Text is plain, with no color at all, when output does not go to a terminal,
with `NO_COLOR` set, with `TERM=dumb`, and where PowerShell's
`$PSStyle.OutputRendering` is `PlainText`. A color never carries meaning on its
own: the words say it too (Error:, Not finished:, Skipped).

## Exceptions

These are not message text, so the roles do not apply:

- Output of other programs, as they print it: WinGet (SSC passes `--retro`,
  WinGet's own option for the terminal's text color), APT, Homebrew, Git,
  Fastfetch, `wsl.exe`, `chsh` and the distribution's own first-run setup.
- The prompt: Powerlevel10k (`config/p10k.zsh`), Oh My Posh
  (`config/powershell/ssc.omp.json`) and the OS logo's color pairs
  (`_ssc_logo_pairs` in `config/zshrc`), which follow each system's brand
  color with their own contrast rules (#9). Where Oh My Posh is not
  running, the profile's fallback for an elevated PowerShell writes ADMIN in
  the error red (`1;31`), or `[ADMIN]` without colors (#94).
- The line editor's suggestion text: PSReadLine's inline prediction in
  PowerShell 7 (`90`, the terminal's dim gray, like Zsh's autosuggestions).
- The banner of get.sh (`banner`): the logo's gradient (`1;38;5;197` to
  `1;38;5;26`) and its version line in the terminal's dimmed text (`2`).
- Cursor and line control (`\r`, `\033[K`) and terminal titles or profile
  switches (iTerm2's `SetProfile`), which draw no colored text.
- Test-only scripts in `tests/`.

## Changing a color

Change the shade in this table and in every place listed under "Where" in one
change, check the contrast on a light and a dark background, and run
`tests/test_colors.py` with the other checks.
