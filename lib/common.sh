_cw_log() {
  printf '%s\n' "$*"
}

_cw_err() {
  printf '%s\n' "$*" >&2
}

_cw_die() {
  _cw_err "$*"
  exit 1
}

case "${0##*/}" in
  common.sh) exit 0 ;;
esac
