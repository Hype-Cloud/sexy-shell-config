# SSC proof of concept for issue #7: stands in for get.sh in the dispatch test.
# It asks one question like the installer does and exits 0 for yes, 3 for no.
# It installs and changes nothing. Like get.sh, it runs only from its last
# line, so a download that is cut off runs nothing.

main() {
  printf 'Continue? [y/N] '
  read -r answer || answer=
  case $answer in
    y|Y) echo "answered yes"; exit 0 ;;
    *) echo "answered no"; exit 3 ;;
  esac
}

main "$@"
