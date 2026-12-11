cw_lock_acquire() {
  _cw_err "etcd lock acquire is not implemented"
  return 2
}

cw_lock_release() {
  _cw_err "etcd lock release is not implemented"
  return 2
}

case "${0##*/}" in
  etcd.sh) exit 0 ;;
esac
