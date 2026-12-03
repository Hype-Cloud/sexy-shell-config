# Sexy Shell Config extras: more aliases for people who want them.
# Off by default. Turn them on or off with: ssc update --extras / ssc update --no-extras
#
# SSC reads this file after its main shortcuts, so a main shortcut with the same
# name wins. Like every SSC shortcut, each one is defined only where its name is
# free: your own aliases and functions (~/.zshrc.local), plugins and installed
# programs keep theirs. Each alias carries its description after " # ".
# Use macOS: or Linux: for platform-only aliases. Extras are distributed
# publicly with SSC: never put private hosts, paths or credentials here.

_ssc_alias ohmyzsh='_ssc_edit "$ZSH/oh-my-zsh.sh"' # Open the Oh My Zsh startup file
_ssc_alias softreload='source ~/.zshrc && echo "ZSH config reloaded from ~/.zshrc"' # Reload Zsh settings in place
(( ! $+commands[docker] )) || _ssc_alias d='docker' # Run Docker
(( ! $+commands[docker] )) || _ssc_alias dps="docker ps" # List running containers
(( ! $+commands[dig] )) || _ssc_alias publicip='dig -4 TXT +short o-o.myaddr.l.google.com @ns1.google.com' # Look up your public IP
(( ! $+commands[lazygit] )) || _ssc_alias lg='lazygit' # Open LazyGit
(( ! $+commands[neowofetch] )) || _ssc_alias neo='neowofetch' # Show system info with Neowofetch
if [[ $_ssc_platform == Darwin ]]; then
  _ssc_alias convhtml='textutil -convert html' # macOS: Convert a file to HTML
else
  _ssc_alias ipconfig='ip address' # Linux: Show local network interfaces
fi
_ssc_alias -s {md,json,cs,ts,html}=_ssc_edit # Open the file in your editor
