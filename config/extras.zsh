# Sexy Shell Config extras: more aliases for people who want them.
# Off by default. Turn them on or off with: ssc-update --extras / ssc-update --no-extras
#
# The main configuration loads after this file, so an alias defined there with
# a different command wins. ~/.zshrc.local loads last and wins over both.
# Like the main configuration, each alias carries its description after " # ".
# Use macOS: or Linux: for platform-only aliases. Extras are distributed
# publicly with SSC: never put private hosts, paths or credentials here.

alias ohmyzsh='_dotfiles_edit "$ZSH/oh-my-zsh.sh"' # Open the Oh My Zsh startup file
alias softreload='source ~/.zshrc && echo "ZSH config reloaded from ~/.zshrc"' # Reload Zsh settings in place
(( ! $+commands[docker] )) || alias d='docker' # Run Docker
(( ! $+commands[docker] )) || alias dps="docker ps" # List running containers
(( ! $+commands[dig] )) || alias publicip='dig -4 TXT +short o-o.myaddr.l.google.com @ns1.google.com' # Look up your public IP
(( ! $+commands[lazygit] )) || alias lg='lazygit' # Open LazyGit
(( ! $+commands[neowofetch] )) || alias neo='neowofetch' # Show system info with Neowofetch
if [[ $_dotfiles_platform == Darwin ]]; then
  alias convhtml='textutil -convert html' # macOS: Convert a file to HTML
else
  alias ipconfig='ip address' # Linux: Show local network interfaces
fi
alias -s {md,json,cs,ts,html}=_dotfiles_edit # Open the file in your editor
