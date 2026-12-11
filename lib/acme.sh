_cw_acme_issue() {
  _cw_err "acme issuance is not implemented"
  return 1
}

case "${0##*/}" in
  acme.sh) exit 0 ;;
esac
