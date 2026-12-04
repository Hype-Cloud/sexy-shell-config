# Use the native Apple silicon Homebrew in /opt/homebrew, also when an Intel
# Homebrew in /usr/local is set up too. The Intel one is left as it is.
if [[ $OSTYPE == darwin* && ( -z ${HOMEBREW_PREFIX:-} || $HOMEBREW_PREFIX == /usr/local ) &&
      -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
  # Newer Homebrew prints nothing when its folders already lead PATH (a
  # non-login shell that inherits PATH), so name the native Homebrew either way.
  export HOMEBREW_PREFIX=/opt/homebrew HOMEBREW_CELLAR=/opt/homebrew/Cellar HOMEBREW_REPOSITORY=/opt/homebrew
  (( ${fpath[(Ie)/opt/homebrew/share/zsh/site-functions]} )) || fpath[1,0]=/opt/homebrew/share/zsh/site-functions
fi
