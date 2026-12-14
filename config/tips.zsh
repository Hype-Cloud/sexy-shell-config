# Sexy Shell Config: ssc tips (the tips shortcut), ssc aliases, ssc help and the
# short tip shown when a new terminal opens. Sourced by ~/.zshrc.

: ${_ssc_data:=${XDG_DATA_HOME:-$HOME/.local/share}/ssc}  # Set by ~/.zshrc; also when loaded alone.
_ssc_tips_off="$_ssc_data/tips-off"
_ssc_status_off="$_ssc_data/status-off"  # status off / status on, in ~/.zshrc.

# Startup tips as "requirements|text". The requirements, joined with +, are
# checked with _ssc_tip_available, so a tip only mentions what this computer
# really has; cmd:NAME needs that SSC shortcut to be SSC's here.
_ssc_tip_list=(
  "fzf|Press Ctrl+R to search your command history. Type a few letters, then press Enter."
  "fzf|Press Ctrl+T to search for a file and insert its path into your command."
  "linux-fzf|Press Alt+C to search for a folder and jump into it."
  "zoxide|Your cd command remembers folders you visit. After visiting ~/Projects/my-app, try cd my-app from another folder."
  "zoxide-fzf|Type zi to pick one of your recent folders from a list."
  "suggest|Faded text after the cursor is a suggestion from your command history. Press → to accept it."
  "omz|Need to run a command as administrator? Press Esc twice to add sudo."
  "linux-omz|Press Alt+← and Alt+→ to go back and forward between folders."
  "|Press Tab to complete commands, file names and options."
  "|Press Ctrl+A to jump to the start of the line and Ctrl+E to jump to the end."
  "linux|Press Ctrl+← and Ctrl+→ to move the cursor one word at a time."
  "|Press Ctrl+W to delete the word before the cursor, or Ctrl+U to delete the whole line."
  "|Need another command first? Press Ctrl+Q, run it, and the one you were typing comes back."
  "|Press Ctrl+L to clear the screen."
  "|Type pwd to see your full current path, even when the prompt shortens it."
  "|Press Ctrl+D on an empty line to exit the shell. Press Ctrl+C to stop a running command."
  "cmd:status|Type status off to skip the system overview when a terminal opens. status on brings it back."
  "cmd:reload|Type reload to restart the shell after you change your settings."
  "cmd:ec|Type ec to add your own aliases in ~/.zshrc.local. SSC updates never change that file."
  "update+cmd:ssc-update|Type ssc-update to update Sexy Shell Config."
  "eza|Type ls -la to also see hidden files, with sizes and dates."
  "fastfetch+cmd:status|Type status to show the system overview again."
  "cmd:docs|Type docs to jump to your Documents folder."
  "cmd:o|Type o . to open the current folder in your file manager."
  "cmd:browse|Type browse example.com to open a website in your default browser."
  "cmd:myip|Type myip to see your local and public IP address. It uses api.ipify.org to look up your public IP."
  "cmd:gp|Type gp to push your commits to your Git remote. It is short for git push."
  "no-clt|Apple's Command Line Tools add compilers, make and Git for development. Install them with: xcode-select --install"
  "cmd:tips|Type tips to see every SSC alias and keyboard shortcut."
  "cmd:aliases|Type aliases to see just the table of SSC aliases."
  "cmd:ssc|Every SSC command also works as ssc COMMAND. Type ssc help to see them all."
)

# Apple's Command Line Tools or Xcode, with a real Git (not the dialog stub).
_ssc_developer_tools() {
  local folder
  folder=$(command xcode-select -p 2>/dev/null) && [[ -x $folder/usr/bin/git ]]
}

_ssc_tip_available() {
  local data=$_ssc_data need
  for need in ${(s:+:)1}; do
    _ssc_tip_requirement "$need" || return
  done
}

_ssc_tip_requirement() {
  local data=$_ssc_data
  case $1 in
    '') return 0 ;;
    cmd:*) _ssc_available "${1#cmd:}" ;;
    linux) [[ $_ssc_platform == Linux ]] ;;
    zoxide|eza|fastfetch) (( $+commands[$1] && ! ${_ssc_off[(Ie)$1]} )) ;;
    fzf) _ssc_fzf_keys ;;
    zoxide-fzf) (( $+commands[zoxide] && ! ${_ssc_off[(Ie)zoxide]} )) && _ssc_fzf_keys ;;
    linux-fzf) [[ $_ssc_platform == Linux ]] && _ssc_fzf_keys ;;
    suggest) [[ -r ${HOMEBREW_PREFIX:-/nonexistent}/share/zsh-autosuggestions/zsh-autosuggestions.zsh ||
                -r /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]] ;;
    omz) [[ -r $data/oh-my-zsh/oh-my-zsh.sh ]] ;;
    linux-omz) [[ $_ssc_platform == Linux && -r $data/oh-my-zsh/oh-my-zsh.sh ]] ;;
    update) [[ -r $data/installer/install.py ]] ;;
    no-clt) [[ $_ssc_platform == Darwin ]] && ! _ssc_developer_tools ;;
    *) return 1 ;;
  esac
}

# fzf's key bindings load later in ~/.zshrc, from `fzf --zsh` or, for older
# fzf on Linux, from its example scripts. Check the same sources here.
_ssc_fzf_keys() {
  (( $+commands[fzf] && ! ${_ssc_off[(Ie)fzf]} )) || return 1
  [[ $_ssc_platform == Darwin ]] && return 0
  [[ -r $_ssc_data/fzf-legacy/shell/key-bindings.zsh ||
     -r /usr/share/doc/fzf/examples/key-bindings.zsh ]] || command fzf --zsh >/dev/null 2>&1
}

_ssc_tips_colors() {
  typeset -gA _ssc_c
  if [[ ( -t 1 || -n ${_ssc_tips_tty-} ) && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
    # SSC's pink, purple and cyan in 256-color shades with about 4.5:1 contrast on
    # white and on black; bold basic cyan turns bright and unreadable on white.
    # Descriptions keep the terminal's own text color, readable on any background.
    _ssc_c=(reset $'\e[0m' dim $'\e[38;5;243m' title $'\e[1;38;5;163m' head $'\e[1;38;5;98m'
            name $'\e[38;5;30m' desc '' cmd $'\e[38;5;243m' key $'\e[1;38;5;30m' tip $'\e[1;38;5;163m')
  else
    _ssc_c=(reset '' dim '' title '' head '' name '' desc '' cmd '' key '' tip '')
  fi
}

_ssc_width() {
  local width=${COLUMNS:-0} size
  if (( width <= 0 )) && { size=$(stty size </dev/tty); } 2>/dev/null; then
    width=${${(s: :)size}[2]}
  fi
  (( width > 0 )) || width=80
  print -r -- $width
}

# _ssc_wrap WIDTH INDENT TEXT: print TEXT in lines of at most WIDTH characters.
# Lines after the first start with INDENT spaces.
_ssc_wrap() {
  local width=$1 pad line='' word
  printf -v pad '%*s' $2 ''
  for word in ${=3}; do
    if [[ -n $line ]] && (( ${#line} + 1 + ${#word} > width )); then
      print -r -- "$line"
      line="$pad$word"
    else
      line+=${line:+ }$word
    fi
  done
  [[ -z $line ]] || print -r -- "$line"
}

_ssc_startup_tip() {
  [[ ! -e $_ssc_tips_off ]] || return 0
  local entry width text='' i
  # Draw random tips until one fits this computer, so only the requirements
  # of the drawn tips are checked. Tips without a requirement always fit.
  for (( i = 0; i < 12; i++ )); do
    entry=${_ssc_tip_list[RANDOM % $#_ssc_tip_list + 1]}
    if _ssc_tip_available ${entry%%|*}; then
      text=${entry#*|}
      break
    fi
  done
  [[ -n $text ]] || return 0
  _ssc_tips_colors
  width=$(_ssc_width)
  local -a lines
  lines=("${(@f)$(_ssc_wrap $(( width - 2 )) 3 "SSC Tip: $text")}")
  lines[1]=${lines[1]/SSC Tip:/$_ssc_c[tip]SSC Tip:$_ssc_c[reset]}
  (( ! ${_ssc_greeted:-0} )) || print -r -- ""  # One empty line below the greeting.
  print -rl -- $lines
  _ssc_tip_shown=1
  # Commands in the alias color, keys in the shortcut color, the rest dimmed.
  local d=$_ssc_c[dim] c=$_ssc_c[name] k=$_ssc_c[key] r=$_ssc_c[reset] tips
  _ssc_name tips tips
  tips=$REPLY
  local more="${d}More:$r ${c}$tips$r $d· Disable:$r ${c}$tips off$r"
  local clean="${d}Clear screen:$r ${k}Ctrl+L$r"
  # The same breakpoints as with plain tips (60 and 36 columns), wider for a longer name.
  if (( width >= ${#tips} * 2 + 52 )); then
    print -r -- "   $more $d·$r $clean"
  elif (( width >= ${#tips} * 2 + 28 )); then
    print -rl -- "   $more" "   $clean"
  else
    print -r -- "   ${c}$tips$r $d·$r ${c}$tips off$r $d·$r ${k}Ctrl+L$r"
  fi
}

# The aliases that are active in this shell, read from the descriptions in the
# SSC configuration files (the same comments the installer reads). Aliases
# that ~/.zshrc.local or the main configuration replaced are left out.
_ssc_tips_aliases() {
  local file line def desc name value ext width platform=macOS
  local -A rows
  local -a files
  [[ $_ssc_platform == Darwin ]] || platform=Linux
  files=("${ZDOTDIR:-$HOME}/.zshrc")
  [[ ${_ssc_extras:-no} != yes ]] || files+=("${ZDOTDIR:-$HOME}/.ssc-extras.zsh")
  for file in $files; do
    [[ -r $file ]] || continue
    for line in "${(@f)$(<$file)}"; do
      [[ $line =~ '^[[:space:]]*(.*\|\|[[:space:]]*)?(_ssc_)?alias[[:space:]]+(.+)$' ]] || continue
      def=$match[3]
      [[ $def == *' # '* ]] || continue
      desc=${def##* [#] }
      def=${def% [#] *}
      if [[ $desc == (macOS|Linux):\ * ]]; then
        [[ ${desc%%:*} == $platform ]] || continue
        desc=${desc#*: }
      fi
      if [[ $def == -s\ * ]]; then
        def=${def#-s }
        name=${def%%=*}
        value=${(Q)def#*=}
        for ext in ${(s:,:)${${name#\{}%\}}}; do
          [[ ${saliases[$ext]-} == $value ]] && rows[.$ext]="$desc"$'\0'"$value"
        done
      else
        name=${def%%=*}
        value=${(Q)def#*=}
        [[ ${aliases[$name]-} == $value ]] && rows[$name]="$desc"$'\0'"$value"
      fi
    done
  done
  (( $#rows )) || return 0
  _ssc_tips_colors
  width=$(_ssc_width)
  local name_width=0 desc_width=0 room entry
  for name in ${(k)rows}; do
    (( ${#name} > name_width )) && name_width=${#name}
    entry=${rows[$name]%%$'\0'*}
    (( ${#entry} > desc_width )) && desc_width=${#entry}
  done
  print -r -- "$_ssc_c[head]Aliases$_ssc_c[reset]"
  for name in ${(ok)rows}; do
    desc=${rows[$name]%%$'\0'*}
    value=${rows[$name]#*$'\0'}
    room=$(( width - name_width - desc_width - 6 ))
    # SSC's own helper functions mean nothing to a reader; the description says it all.
    [[ $value != _* ]] || value=''
    if (( room >= 12 )) && [[ -n $value ]]; then
      (( ${#value} <= room )) || value="${value[1,room-1]}…"
      printf '  %s%-*s%s  %s%-*s%s  %s%s%s\n' "$_ssc_c[name]" $name_width "$name" "$_ssc_c[reset]" \
        "$_ssc_c[desc]" $desc_width "$desc" "$_ssc_c[reset]" "$_ssc_c[cmd]" "$value" "$_ssc_c[reset]"
    else
      printf '  %s%-*s%s  %s%s%s\n' "$_ssc_c[name]" $name_width "$name" "$_ssc_c[reset]" \
        "$_ssc_c[desc]" "$desc" "$_ssc_c[reset]"
    fi
  done
}

# _ssc_tips_rows KEY TEXT [KEY TEXT ...]: a two-column list that wraps the text.
_ssc_tips_rows() {
  local width=$(_ssc_width) key_width=0 line i color
  local -a pairs=("$@") lines
  for (( i = 1; i <= $#pairs; i += 2 )); do
    (( ${#pairs[i]} > key_width )) && key_width=${#pairs[i]}
  done
  for (( i = 1; i <= $#pairs; i += 2 )); do
    lines=("${(@f)$(_ssc_wrap $(( width - key_width - 5 )) 0 "${pairs[i+1]}")}")
    color=$_ssc_c[name]
    [[ ${pairs[i]} != (Ctrl|Alt|Esc|Tab|→)* ]] || color=$_ssc_c[key]
    printf '  %s%-*s%s  %s\n' "$color" $key_width "${pairs[i]}" "$_ssc_c[reset]" "$lines[1]"
    for line in "${(@)lines[2,-1]}"; do
      printf '  %-*s  %s\n' $key_width '' "$line"
    done
  done
}

# _ssc_bound KEY WIDGET: whether KEY runs WIDGET in this shell.
_ssc_bound() {
  [[ $(bindkey -M main "$1" 2>/dev/null) == *" $2" ]]
}

# The controls for what a new terminal shows. --install adds Ctrl+L and tips,
# for the installer's summary; tips shows those in its own sections.
_ssc_tips_controls() {
  _ssc_tips_colors
  local -a rows
  local overview tips
  _ssc_name status status; overview=$REPLY
  _ssc_name tips tips; tips=$REPLY
  if [[ -e $_ssc_status_off ]]; then
    rows+=("$overview on" "Show the system overview again when a terminal opens")
  else
    rows+=("$overview off" "Skip the system overview when a terminal opens ($overview still shows it)")
  fi
  if [[ -e $_ssc_tips_off ]]; then
    rows+=("$tips on" "Show a short tip again when a terminal opens")
  else
    rows+=("$tips off" "Skip the short tip when a terminal opens")
  fi
  if [[ -r $_ssc_data/version ]]; then
    _ssc_name update; local update=$REPLY
    if [[ -e $_ssc_data/updates/notify-off ]]; then
      rows+=("$update notify on" "Check GitHub for a new SSC release once a day and show a notice ($update check checks now)")
    else
      rows+=("$update notify off" "Stop the daily check for a new SSC release and its notice ($update check still works)")
    fi
  fi
  print -r -- "$_ssc_c[head]Startup screen$_ssc_c[reset]"
  _ssc_tips_rows "${rows[@]}"
}

# The installer's short list of first commands: _ssc_tips_welcome [RESTORE_COMMAND].
# Only commands this computer has; the full tables stay in tips and aliases.
_ssc_tips_welcome() {
  _ssc_tips_colors
  local tips overview reload
  _ssc_name tips tips; tips=$REPLY
  _ssc_name status status; overview=$REPLY
  _ssc_name reload reload; reload=$REPLY
  local -a rows=("$tips" "Explore your new terminal" "$reload" "Restart Zsh")
  if (( $+commands[fastfetch] )); then
    if [[ -e $_ssc_status_off ]]; then
      rows+=("$overview on" "Show the system overview at startup again")
    else
      rows+=("$overview off" "Hide the system overview at startup")
    fi
  fi
  if [[ -e $_ssc_tips_off ]]; then
    rows+=("$tips on" "Show startup tips again")
  else
    rows+=("$tips off" "Hide startup tips")
  fi
  local restore=${1:-ssc-restore}
  if [[ $restore == ssc-restore ]]; then
    _ssc_name restore ssc-restore
    rows+=("$REPLY" "Restore your original shell configuration")
  fi
  print -r -- "$_ssc_c[head]Make yourself at home$_ssc_c[reset]"
  _ssc_tips_rows "${rows[@]}"
  # Optional parts that exist already (#108): one line, nothing asked.
  if [[ ${_ssc_extras:-no} != yes ]]; then
    local update view=''
    _ssc_name update ssc-update; update=$REPLY
    ! _ssc_available ecx || view=', ecx lists them'
    print -r -- "$_ssc_c[dim]Optional: Extras are more shortcuts, not programs ($update --extras turns them on$view). Optional tools such as jq and ripgrep: the direct installer's --with-tools (INSTALLATION.md).$_ssc_c[reset]"
  fi
  # A checkout's long restore command gets its own line instead of widening the table.
  [[ $restore == ssc-restore ]] ||
    print -rl -- "" "To restore your original shell configuration, run:" "  $_ssc_c[name]$restore$_ssc_c[reset]"
}

_ssc_tips_show() {
  _ssc_tips_colors
  local data=$_ssc_data alt=Alt
  local -a keys folders
  print -r -- ""
  print -r -- "  $_ssc_c[title]Sexy Shell Config$_ssc_c[reset]  $_ssc_c[dim]tips$_ssc_c[reset]"
  print -r -- ""
  _ssc_tips_aliases
  print -r -- ""

  if (( $+widgets[fzf-history-widget] )); then
    keys+=("Ctrl+R" "Search your command history (fzf)")
  elif _ssc_bound '^R' history-incremental-search-backward; then
    keys+=("Ctrl+R" "Search your command history")
  fi
  (( ! $+widgets[fzf-file-widget] )) || keys+=("Ctrl+T" "Search for a file and insert its path (fzf)")
  [[ $_ssc_platform != Linux ]] || (( ! $+widgets[fzf-cd-widget] )) ||
    keys+=("$alt+C" "Search for a folder and jump into it (fzf)")
  (( ! $+functions[_zsh_autosuggest_start] )) ||
    keys+=("→" "Accept the faded suggestion from your history")
  (( ! $+widgets[sudo-command-line] )) || keys+=("Esc Esc" "Add sudo to the start of the command")
  [[ $_ssc_platform != Linux ]] || (( ! $+widgets[dirhistory_zle_dirhistory_back] )) ||
    keys+=("$alt+← / →" "Go back and forward between folders")
  keys+=("Tab" "Complete commands, file names and options")
  ! _ssc_bound '^A' beginning-of-line || ! _ssc_bound '^E' end-of-line ||
    keys+=("Ctrl+A / Ctrl+E" "Jump to the start or end of the line")
  # macOS uses Ctrl+← and Ctrl+→ to switch desktops, so they are left out there.
  [[ $_ssc_platform != Linux ]] || ! _ssc_bound '^[[1;5D' backward-word || ! _ssc_bound '^[[1;5C' forward-word ||
    keys+=("Ctrl+← / Ctrl+→" "Move the cursor one word left or right")
  ! _ssc_bound '^W' backward-kill-word || keys+=("Ctrl+W" "Delete the word before the cursor")
  ! _ssc_bound '^U' kill-whole-line || keys+=("Ctrl+U" "Delete the whole line")
  ! _ssc_bound '^Q' push-line || keys+=("Ctrl+Q" "Put the line aside, run another command, then get it back")
  ! _ssc_bound '^L' clear-screen || keys+=("Ctrl+L" "Clear the screen")
  keys+=("Ctrl+C" "Cancel the running command or clear the line")
  keys+=("Ctrl+D" "On an empty line: exit the shell")
  print -r -- "$_ssc_c[head]Keyboard shortcuts$_ssc_c[reset]"
  _ssc_tips_rows "${keys[@]}"
  print -r -- ""

  if (( $+functions[__zoxide_z] )); then
    folders=("cd my-app" "Jump to a folder you visited before, from anywhere, by part of its name (zoxide)"
             "cd -" "Go back to the previous folder")
    (( ! $+functions[__zoxide_zi] )) || folders+=("zi" "Pick one of your recent folders from a list")
    print -r -- "$_ssc_c[head]Folders$_ssc_c[reset]"
    _ssc_tips_rows "${folders[@]}"
    print -r -- ""
  fi

  local edit update restore help
  _ssc_name edit ec zshconfig; edit=$REPLY
  _ssc_name update ssc-update; update=$REPLY
  _ssc_name restore ssc-restore; restore=$REPLY
  _ssc_name help; help=$REPLY
  print -r -- "$_ssc_c[head]Your configuration$_ssc_c[reset]"
  _ssc_tips_rows \
    "~/.zshrc.local" "Your own aliases and settings, for example: alias gs='git status'. It wins over SSC and updates never change it. Open it with: $edit" \
    "Extras" "$( [[ ${_ssc_extras:-no} == yes ]] && print -r -- "On. Turn them off with: $update --no-extras" || print -r -- "Off. More aliases for Docker, LazyGit and more: $update --extras" )" \
    ${${(M)_ssc_platform:#Darwin}:+"Developer tools"} \
    ${${(M)_ssc_platform:#Darwin}:+"$( _ssc_developer_tools && print "Apple's Command Line Tools are installed." || print "Not installed. Compilers, make and Apple's Git for development: xcode-select --install" )"}
  print -r -- ""

  _ssc_tips_controls
  print -r -- ""

  print -r -- "$_ssc_c[head]SSC commands$_ssc_c[reset]"
  local -a commands=("$help" "Every SSC command, with its shortcut where this shell has one")
  if [[ -r $data/installer/install.py ]]; then
    commands+=("$update" "Update SSC to the latest release, after a backup in ~/SSC Backups"
               "$restore" "Remove SSC and bring back your shell from before SSC. If the shell does not start, run: ${data/#$HOME/~}/installer/install.sh restore")
  else
    commands+=("Restore" "Remove SSC and bring back your shell from before SSC: run ./install.sh restore in your SSC folder")
  fi
  _ssc_tips_rows "${commands[@]}"
  print -r -- ""
}

# ssc aliases: the alias table on its own, as the installer shows it.
_ssc_aliases() {
  _ssc_tips_colors
  _ssc_tips_aliases
}

# ssc tips [on|off]
_ssc_tips() {
  case ${1:-} in
    '')
      # Taller than the window: show it from the top in less, which says how
      # to scroll and quit, and leaves the text on screen afterwards.
      local text
      if [[ -t 1 ]] && (( $+commands[less] && LINES > 0 )); then
        text=$(_ssc_tips_tty=1 _ssc_tips_show)
        if (( ${#${(f)text}} >= LINES )); then
          # Ctrl+X closes it, the same key that closes Nano, and so does q.
          # The hint below the text stands out in SSC's pink. An older less
          # without these options gets just q and its usual prompt style.
          local keys
          local -a styled=(--use-color --color=PkM)
          if keys=$(command mktemp "${TMPDIR:-/tmp}/ssc-tips.XXXXXX") &&
              print -r -- $'#command\n^X quit' >| "$keys" &&
              [[ -z $(command less "--lesskey-src=$keys" $styled /dev/null </dev/null 2>&1 >/dev/null) ]]; then
            print -r -- "$text"$'\n' | command less -R -X -K "--lesskey-src=$keys" $styled \
              -P ' Ctrl+X or q to close (Ctrl+X also closes Nano) '
          else
            print -r -- "$text"$'\n' | command less -R -X -K -P ' q to close '
          fi
          [[ -z $keys ]] || command rm -f -- "$keys"
          return 0
        fi
        print -r -- "$text"
      else
        _ssc_tips_show
      fi
      ;;
    on)
      command rm -f -- "$_ssc_tips_off"
      print -r -- 'Startup tips are on. A new terminal window shows one tip.'
      ;;
    off)
      _ssc_name tips tips
      command mkdir -p -- "${_ssc_tips_off:h}" && : >| "$_ssc_tips_off" &&
        print -r -- "Startup tips are off. Turn them back on with: $REPLY on"
      ;;
    *)
      _ssc_name tips tips
      print -u2 -- "Usage: $REPLY, $REPLY on, or $REPLY off"
      return 2
      ;;
  esac
}

# ssc help: every SSC command with its shortcut, or why this shell has none.
_ssc_help() {
  _ssc_tips_colors
  local ns entry command args text shortcut name note
  local -a rows here taken
  _ssc_name; ns=$REPLY
  print -r -- ""
  print -r -- "  $_ssc_c[title]Sexy Shell Config$_ssc_c[reset]  $_ssc_c[dim]help$_ssc_c[reset]"
  print -r -- ""
  print -r -- "Usage: $ns COMMAND"
  print -r -- ""
  # command;arguments;shortcuts;description
  for entry in \
      "tips;[on|off];tips;Show all tips, or turn the startup tip on or off" \
      "status;[on|off];status;Show the system overview, or turn it on or off at startup" \
      "logo color;[on|off];logo;Color the prompt's Linux logo by distribution, or keep it monochrome" \
      "logo background;[on|off];logo;Choose a colored segment or a colored glyph on a neutral segment" \
      "aliases;;aliases;Show the table of SSC aliases" \
      "edit;;ec zshconfig;Edit your personal shell settings (~/.zshrc.local)" \
      "reload;;reload;Restart Zsh to use changed settings" \
      ${${commands[pwsh]:+x}:+"shell;pwsh|zsh;;Switch this tab to PowerShell 7 and back, without stacking shells"} \
      "shell speed;[on|off];;How long this Zsh's configuration took to load, or show it at each new Zsh" \
      "default-shell;[pwsh|zsh|restore];;Show or choose the shell new terminal tabs start in (add --login for your account's login shell)" \
      "update;[--extras|--no-extras];ssc-update;Update SSC, or turn the extra aliases on or off" \
      "update check;;;Ask GitHub now whether a newer SSC release exists" \
      "update dismiss;;;Stop showing the notice for the release it names" \
      "update notify;[on|off];;Turn the daily update check and its notice on or off" \
      "restore;;ssc-restore;Restore your original shell configuration" \
      ${${(M)_ssc_platform:#Darwin}:+"touch-id;[on|off];;Use Touch ID for sudo, or stop using it"} \
      "vscode;[on|off];;MesloLGS NF in VS Code's terminal, for the prompt's icons" \
      "help;;;Show this list"; do
    command=${entry%%;*}; entry=${entry#*;}
    args=${entry%%;*}; entry=${entry#*;}
    shortcut=${entry%%;*}; text=${entry#*;}
    here=() taken=()
    for name in ${=shortcut}; do
      if _ssc_available $name; then here+=($name); else taken+=($name); fi
    done
    note=''
    (( ! $#here )) || note=" Shortcut: ${(j:, :)here}."
    (( ! $#taken )) || note+=" ${(j:, :)taken}: the name belongs to something else here."
    rows+=("$ns $command${args:+ $args}" "$text.$note")
  done
  print -r -- "$_ssc_c[head]Commands$_ssc_c[reset]"
  _ssc_tips_rows "${rows[@]}"
  print -r -- ""
  print -r -- "$_ssc_c[head]Shortcuts$_ssc_c[reset]"
  _ssc_tips_rows \
    "Your names first" "A shortcut is set up only where its name is free: your aliases and functions, plugins and installed programs keep theirs. Programs installed later get their name back the next time Zsh starts." \
    "Turn one off" "Add it to ssc_skip_shortcuts in ~/.zshrc.local, for example: ssc_skip_shortcuts=(gp docs)"
  [[ $ns != _ssc_command ]] ||
    print -r -- "Both ssc and sexy-shell-config belong to other commands here, so use _ssc_command."
  print -r -- ""
}

# ssc help TOPIC, ssc TOPIC help, ssc TOPIC --help (#94): one command family,
# with its forms and what they do. Read only: nothing runs, nothing is asked
# or written. A shortcut gives the help of its command (ec: edit).
_ssc_help_topic() {
  _ssc_tips_colors
  local ns topic=$1 purpose
  local -a rows
  _ssc_name; ns=$REPLY
  case $topic in
    ssc-update) topic=update ;;
    ssc-restore) topic=restore ;;
    ec|zshconfig) topic=edit ;;
    zsh|pwsh|ps|debian|ubuntu) topic=shell ;;
    -h|--help) topic=help ;;
  esac
  case $topic in
    tips)
      purpose='Tips for SSC: shortcuts, keys and commands'
      rows=("$ns tips" "Show all tips (in a pager when they do not fit)."
            "$ns tips on|off" "Show a tip when a terminal opens, or stop it. Kept for new terminals.") ;;
    aliases)
      purpose="The table of SSC's aliases"
      rows=("$ns aliases" "Show each alias SSC set up here, with what it runs.") ;;
    status)
      purpose='The system overview (Fastfetch)'
      rows=("$ns status" "Show the overview now."
            "$ns status on|off" "Show it when a terminal opens, or stop it. Kept for new terminals.") ;;
    logo)
      purpose="The Linux logo in the prompt"
      rows=("$ns logo" "Show both settings."
            "$ns logo color on|off" "The logo in its distribution's color, or monochrome."
            "$ns logo background on|off" "A colored segment, or a colored logo on a neutral segment.") ;;
    edit)
      purpose='Your own shell settings'
      rows=("$ns edit" "Open ~/.zshrc.local in your editor. It is read after SSC's settings and is never replaced."
            "Shortcuts" "ec, zshconfig, where the names are free.") ;;
    reload)
      purpose='Load changed settings'
      rows=("$ns reload" "Start this Zsh again, in this tab, with the current settings.") ;;
    shell)
      purpose='Switch this tab between Zsh and PowerShell 7'
      rows=("$ns shell pwsh" "PowerShell 7 in this tab; its ssc shell zsh (or exit) comes back to this Zsh."
            "$ns shell zsh" "Back to the Zsh this tab came from."
            "$ns shell speed [on|off]" "How long this Zsh's configuration took to load, or show it at each new Zsh (off by default).")
      [[ -z ${WSL_DISTRO_NAME-} ]] || rows+=(
            "$ns pwsh" "In WSL: PowerShell 7 on Windows, or this distribution's own if you chose local (pwsh too, where no pwsh is installed here)."
            "$ns pwsh win|local" "This time PowerShell 7 on Windows, or the pwsh installed in this distribution."
            "$ns pwsh --default [win|local]" "Show or choose which one pwsh opens in this distribution; --reset-default goes back to Windows."
            "pwshl, pwshdl, pwshrd" "Shortcuts for ssc pwsh local, --default local and --reset-default, where the names are free."
            "$ns NAME" "SSC's Zsh in the WSL distribution NAME (debian, ubuntu...), in this tab; exit comes back.") ;;
    default-shell)
      purpose='The shell new terminal tabs start in'
      rows=("$ns default-shell [show]" "Show it."
            "$ns default-shell pwsh|zsh" "Choose PowerShell 7 or Zsh. Add --login to change your account's login shell instead.")
      [[ -z ${WSL_DISTRO_NAME-} ]] || rows+=(
            "$ns default-shell zsh NAME" "In WSL: Windows Terminal's new tabs open SSC's Zsh in distribution NAME (also: $ns default-shell NAME).")
      if [[ -n ${WSL_DISTRO_NAME-} ]]; then
        rows+=("$ns default-shell restore" "In WSL: undo SSC's most recent change of Windows Terminal's default profile, unless you changed it since."
               "$ns default-shell restore --original" "In WSL: set back the default profile from before SSC.")
      else
        rows+=("$ns default-shell restore" "Set back what was there before SSC changed it, unless you changed it since.")
      fi
      rows+=("$ns default shell" "The same as $ns default-shell.") ;;
    update)
      purpose='Update SSC, check for a release, change a setting'
      rows=("$ns update" "Update SSC to the latest release. Shortcut: ssc-update."
            "$ns update --extras|--no-extras" "Also turn the extra aliases on or off (and --import-aliases, --force-nano, --powershell, each with --no-)."
            "$ns update check" "Ask GitHub now whether a newer release is out."
            "$ns update dismiss" "Stop showing the notice for the release it names."
            "$ns update notify [on|off]" "Show, or turn on or off, the daily check and its notice.") ;;
    restore)
      purpose='Your shell from before SSC'
      rows=("$ns restore" "After a yes, put back your shell configuration from before SSC, with the installer copy SSC keeps (no download). Shortcut: ssc-restore."
            "$ns restore --offline" "The same: restore here never downloads anything."
            "Without SSC" "~/.local/share/ssc/installer/install.sh restore")
      [[ -z ${WSL_DISTRO_NAME-} ]] || rows+=(
            "Windows" "SSC's Windows Terminal profile for this distribution goes too. PowerShell, fonts and the rest on Windows: ssc restore in PowerShell.") ;;
    touch-id)
      [[ $_ssc_platform == Darwin ]] || { print -u2 -r -- "$ns touch-id is for macOS."; return 2; }
      purpose='Touch ID for sudo'
      rows=("$ns touch-id [status]" "Whether sudo accepts Touch ID."
            "$ns touch-id on|off" "Use Touch ID for sudo, or stop using it.") ;;
    vscode)
      purpose="VS Code's terminal font"
      rows=("$ns vscode [show]" "Which font VS Code's integrated terminal uses."
            "$ns vscode on|off" "Set MesloLGS NF there, only where no font is set (a font of your own stays), or remove what SSC set.")
      [[ -z ${WSL_DISTRO_NAME-} ]] || rows+=(
            "WSL" "VS Code draws its terminal on Windows: run ssc vscode in PowerShell on Windows.") ;;
    help)
      purpose="SSC's commands"
      rows=("$ns help" "The list of commands."
            "$ns help COMMAND" "Help for one command (also: $ns COMMAND help, or --help).") ;;
    *)
      print -u2 -r -- "No help for $topic. Commands: tips, status, logo, aliases, edit, reload, shell, default-shell, update, restore${${(M)_ssc_platform:#Darwin}:+, touch-id}, vscode. All: $ns help"
      return 2 ;;
  esac
  print -r -- ""
  print -r -- "  $_ssc_c[title]$ns $topic$_ssc_c[reset]  $_ssc_c[dim]$purpose$_ssc_c[reset]"
  print -r -- ""
  _ssc_tips_rows "${rows[@]}"
  print -r -- ""
}
