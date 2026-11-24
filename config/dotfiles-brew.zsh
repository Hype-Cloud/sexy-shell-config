if [[ -z ${HOMEBREW_PREFIX:-} ]]; then
  if (( $+commands[brew] )); then
    eval "$(brew shellenv)"
  elif [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [[ -x /home/linuxbrew/.linuxbrew/bin/brew ]]; then
    eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
  elif [[ -x $HOME/.linuxbrew/bin/brew ]]; then
    eval "$("$HOME/.linuxbrew/bin/brew" shellenv)"
  fi
fi
