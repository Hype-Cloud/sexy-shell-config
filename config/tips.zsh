# Sexy Shell Config: the `tips` command and the short tip shown when a new
# terminal opens. Sourced by ~/.zshrc. Commands: tips, tips on, tips off.

: ${_ssc_data:=${XDG_DATA_HOME:-$HOME/.local/share}/ssc}  # Set by ~/.zshrc; also when loaded alone.
_ssc_tips_off="$_ssc_data/tips-off"
_ssc_status_off="$_ssc_data/status-off"  # status off / status on, in ~/.zshrc.

# Startup tips as "requirement|text". The requirement is checked with
# _ssc_tip_available, so a tip only mentions what this computer really has.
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
  "|Press Ctrl+D on an empty line to exit the shell. Press Ctrl+C to stop a running command."
  "|Type status off to skip the system overview when a terminal opens. status on brings it back."
  "|Type reload to restart the shell after you change your settings."
  "|Type ec to add your own aliases in ~/.zshrc.local. SSC updates never change that file."
  "update|Type ssc-update to update Sexy Shell Config."
  "eza|Type ls -la to also see hidden files, with sizes and dates."
  "fastfetch|Type status to show the system overview again."
  "|Type docs to jump to your Documents folder."
  "|Type o . to open the current folder in your file manager."
  "|Type browse example.com to open a website in your default browser."
  "|Type myip to see your local and public IP address. It uses api.ipify.org to look up your public IP."
  "|Type gp to push your commits to your Git remote. It is short for git push."
  "no-clt|Apple's Command Line Tools add compilers, make and Git for development. Install them with: xcode-select --install"
  "|Type tips to see every SSC alias and keyboard shortcut."
  "|Type aliases to see just the table of SSC aliases."
)

# Apple's Command Line Tools or Xcode, with a real Git (not the dialog stub).
_ssc_developer_tools() {
  local folder
  folder=$(command xcode-select -p 2>/dev/null) && [[ -x $folder/usr/bin/git ]]
}

_ssc_tip_available() {
  local data=$_ssc_data
  case $1 in
    '') return 0 ;;
    linux) [[ $_ssc_platform == Linux ]] ;;
    zoxide|eza|fastfetch) (( $+commands[$1] )) ;;
    fzf) _ssc_fzf_keys ;;
    zoxide-fzf) (( $+commands[zoxide] )) && _ssc_fzf_keys ;;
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
  (( $+commands[fzf] )) || return 1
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
            name $'\e[38;5;30m' desc '' cmd $'\e[38;5;130m' key $'\e[1;38;5;30m' tip $'\e[1;38;5;163m')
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
  # Commands in the alias color, keys in the shortcut color, the rest dimmed.
  local d=$_ssc_c[dim] c=$_ssc_c[name] k=$_ssc_c[key] r=$_ssc_c[reset]
  local more="${d}More:$r ${c}tips$r $d· Disable:$r ${c}tips off$r"
  local clean="${d}Clear screen:$r ${k}Ctrl+L$r"
  if (( width >= 60 )); then
    print -r -- "   $more $d·$r $clean"
  elif (( width >= 36 )); then
    print -rl -- "   $more" "   $clean"
  else
    print -r -- "   ${c}tips$r $d·$r ${c}tips off$r $d·$r ${k}Ctrl+L$r"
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
      [[ $line =~ '^[[:space:]]*(.*\|\|[[:space:]]*)?alias[[:space:]]+(.+)$' ]] || continue
      def=$match[2]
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
  if [[ -e $_ssc_status_off ]]; then
    rows+=("status on" "Show the system overview again when a terminal opens")
  else
    rows+=("status off" "Skip the system overview when a terminal opens (status still shows it)")
  fi
  if [[ -e $_ssc_tips_off ]]; then
    rows+=("tips on" "Show a short tip again when a terminal opens")
  else
    rows+=("tips off" "Skip the short tip when a terminal opens")
  fi
  print -r -- "$_ssc_c[head]Startup screen$_ssc_c[reset]"
  _ssc_tips_rows "${rows[@]}"
}

# The installer's short list of first commands: _ssc_tips_welcome [RESTORE_COMMAND].
# Only commands this computer has; the full tables stay in tips and aliases.
_ssc_tips_welcome() {
  _ssc_tips_colors
  local -a rows=("tips" "Explore your new terminal" "reload" "Restart Zsh")
  if (( $+commands[fastfetch] )); then
    if [[ -e $_ssc_status_off ]]; then
      rows+=("status on" "Show the system overview at startup again")
    else
      rows+=("status off" "Hide the system overview at startup")
    fi
  fi
  if [[ -e $_ssc_tips_off ]]; then
    rows+=("tips on" "Show startup tips again")
  else
    rows+=("tips off" "Hide startup tips")
  fi
  local restore=${1:-ssc-restore}
  [[ $restore != ssc-restore ]] || rows+=("ssc-restore" "Restore your original shell configuration")
  print -r -- "$_ssc_c[head]Make yourself at home$_ssc_c[reset]"
  _ssc_tips_rows "${rows[@]}"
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

  print -r -- "$_ssc_c[head]Your configuration$_ssc_c[reset]"
  _ssc_tips_rows \
    "~/.zshrc.local" "Your own aliases and settings, for example: alias gs='git status'. It wins over SSC and updates never change it. Open it with: ec" \
    "Extras" "$( [[ ${_ssc_extras:-no} == yes ]] && print 'On. Turn them off with: ssc-update --no-extras' || print 'Off. More aliases for Docker, LazyGit and more: ssc-update --extras' )" \
    ${${(M)_ssc_platform:#Darwin}:+"Developer tools"} \
    ${${(M)_ssc_platform:#Darwin}:+"$( _ssc_developer_tools && print "Apple's Command Line Tools are installed." || print "Not installed. Compilers, make and Apple's Git for development: xcode-select --install" )"}
  print -r -- ""

  _ssc_tips_controls
  print -r -- ""

  print -r -- "$_ssc_c[head]Update and restore$_ssc_c[reset]"
  local -a update
  if [[ -r $data/installer/install.py ]]; then
    update+=("ssc-update" "Update SSC to the latest release, after a backup in ~/SSC Backups"
             "ssc-restore" "Remove SSC and bring back your shell from before SSC. If the shell does not start, run: ${data/#$HOME/~}/installer/install.sh restore")
  else
    update+=("Restore" "Remove SSC and bring back your shell from before SSC: run ./install.sh restore in your SSC folder")
  fi
  _ssc_tips_rows "${update[@]}"
  print -r -- ""
}

# The alias table on its own, as the installer shows it.
aliases() {
  _ssc_tips_colors
  _ssc_tips_aliases
}

tips() {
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
      command mkdir -p -- "${_ssc_tips_off:h}" && : >| "$_ssc_tips_off" &&
        print -r -- 'Startup tips are off. Turn them back on with: tips on'
      ;;
    *)
      print -u2 'Usage: tips, tips on, or tips off'
      return 2
      ;;
  esac
}
