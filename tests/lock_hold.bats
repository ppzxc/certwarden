#!/usr/bin/env bats

setup() {
  unset ETCDCTL_ENDPOINTS
  unset ETCDCTL_DIAL_TIMEOUT
  unset ETCDCTL_COMMAND_TIMEOUT
  unset ETCD_LOCK_KEY
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/lock_etcd.sh"
  cw_test_etcd_start 23791 23891
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/lib/common.sh"
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/lib/lock.sh"
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/plugins/lock/etcd.sh"
}

teardown() {
  cw_test_etcd_stop
}

@test "dead keepalive child: hold returns 2" {
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]

  status=0
  cw_lock_hold || status=$?
  [ "$status" -eq 0 ]

  kill "$_cw_etcd_keepalive_pid"

  status=0
  cw_lock_hold || status=$?
  [ "$status" -eq 2 ]
}

@test "dead keepalive: hold is 2, release is 0, and the key has no value" {
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]

  kill "$_cw_etcd_keepalive_pid"

  hold=0
  cw_lock_hold || hold=$?
  release=0
  cw_lock_release || release=$?
  [ "$hold" -eq 2 ]
  [ "$release" -eq 0 ]

  json=$(_cw_test_get_json /locks/certwarden)
  case $json in
    *'"value"'*)
      printf 'key still present: %s\n' "$json" >&2
      return 1
      ;;
  esac
}

@test "other Cycle marker: hold is 2, release is 0, and the value stays" {
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]

  etcdctl put /locks/certwarden other-cycle \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s

  hold=0
  cw_lock_hold || hold=$?
  release=0
  cw_lock_release || release=$?
  [ "$hold" -eq 2 ]
  [ "$release" -eq 0 ]
  [ "$(_cw_test_decoded /locks/certwarden)" = "other-cycle" ]
}
