if [[ $OSTYPE == darwin* && -z ${HOMEBREW_PREFIX:-} ]]; then
  if (( $+commands[brew] )); then
    eval "$(brew shellenv)"
  elif [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  fi
fi
