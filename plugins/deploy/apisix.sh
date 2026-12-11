cw_deploy_get_expiry_epoch() {
  _cw_err "apisix expiry lookup is not implemented"
  return 2
}

cw_deploy_apply() {
  _cw_err "apisix deploy is not implemented"
  return 2
}

case "${0##*/}" in
  apisix.sh) exit 0 ;;
esac
