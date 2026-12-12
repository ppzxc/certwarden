#!/bin/sh
_cw_lock_plugin() {
  _cw_backend=${LOCK_BACKEND:-etcd}
  case "$_cw_backend" in
    *[!a-z0-9_]*)
      _cw_err "invalid LOCK_BACKEND"
      return 2
      ;;
  esac
  if [ -z "${CERTWARDEN_ROOT:-}" ]; then
    _cw_err "CERTWARDEN_ROOT is not set"
    return 2
  fi
  if [ ! -f "$CERTWARDEN_ROOT/plugins/lock/${_cw_backend}.sh" ]; then
    _cw_err "lock plugin not found"
    return 2
  fi
  # shellcheck disable=SC1090
  . "$CERTWARDEN_ROOT/plugins/lock/${_cw_backend}.sh"
}

_cw_lock_acquire() {
  _cw_lock_plugin || return $?
  cw_lock_acquire "$@"
}

# shellcheck disable=SC2120
_cw_lock_release() {
  _cw_lock_plugin || return $?
  cw_lock_release "$@"
}

_cw_lock_hold() {
  _cw_lock_plugin || return $?
  cw_lock_hold "$@"
}

_cw_lock_exit_trap() {
  _cw_lock_exit_status=$?
  trap - EXIT INT TERM
  _cw_lock_release "$@" || true
  exit "$_cw_lock_exit_status"
}
