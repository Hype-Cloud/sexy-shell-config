# Use the native Apple silicon Homebrew in /opt/homebrew, also when an Intel
# Homebrew in /usr/local is set up too. The Intel one is left as it is.
if [[ $OSTYPE == darwin* && ${HOMEBREW_PREFIX:-} != /opt/homebrew && -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
fi
