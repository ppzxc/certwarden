#!/usr/bin/env bats

setup() {
  unset ETCDCTL_ENDPOINTS
  unset ETCDCTL_DIAL_TIMEOUT
  unset ETCDCTL_COMMAND_TIMEOUT
  unset CERTWARDEN_ETCD_LOCK_KEY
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
  if [ -n "${CW_HOLDER_PID:-}" ]; then
    kill "$CW_HOLDER_PID" 2> /dev/null || true
  fi
  if [ -n "${CW_HOLDER_KEEPALIVE:-}" ]; then
    kill "$CW_HOLDER_KEEPALIVE" 2> /dev/null || true
  fi
  if [ -n "${_cw_test_holder_sleep:-}" ]; then
    kill "$_cw_test_holder_sleep" 2> /dev/null || true
  fi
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
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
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

@test "this Cycle marker prefix: hold is 2, release is 0, and the value stays" {
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]
  prefix=${_cw_etcd_marker%% *}
  [ -n "$prefix" ]
  [ "$prefix" != "$_cw_etcd_marker" ]

  etcdctl put /locks/certwarden "$prefix" \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s

  hold=0
  cw_lock_hold || hold=$?
  release=0
  cw_lock_release || release=$?
  [ "$hold" -eq 2 ]
  [ "$release" -eq 0 ]
  [ "$(_cw_test_decoded /locks/certwarden)" = "$prefix" ]
}

_cw_test_start_holder() {
  _cw_test_holder_dir=$BATS_TEST_TMPDIR/holder
  mkdir -p "$_cw_test_holder_dir"
  cat > "$BATS_TEST_TMPDIR/holder.sh" << 'EOF'
#!/bin/sh
set -eu
root=$1
out=$2
CERTWARDEN_ROOT=$root
export CERTWARDEN_ROOT
. "$CERTWARDEN_ROOT/lib/common.sh"
. "$CERTWARDEN_ROOT/lib/lock.sh"
_cw_test_exit_trap() {
  _cw_test_status=$?
  trap - EXIT INT TERM
  _cw_lock_release || true
  exit "$_cw_test_status"
}
trap _cw_test_exit_trap EXIT INT TERM
_cw_lock_acquire || exit $?
printf '%s\n' "$_cw_etcd_keepalive_pid" > "$out/keepalive.pid"
printf '%s\n' "$_cw_etcd_lease_hex" > "$out/lease.hex"
sleep 30 &
printf '%s\n' "$!" > "$out/sleep.pid"
wait "$!"
EOF
  sh "$BATS_TEST_TMPDIR/holder.sh" "$CERTWARDEN_ROOT" "$_cw_test_holder_dir" &
  CW_HOLDER_PID=$!
  i=0
  while [ ! -s "$_cw_test_holder_dir/keepalive.pid" ] || [ ! -s "$_cw_test_holder_dir/lease.hex" ]; do
    i=$((i + 1))
    if [ "$i" -ge 100 ]; then
      printf 'holder did not acquire\n' >&2
      return 1
    fi
    sleep 0.05
  done
  CW_HOLDER_KEEPALIVE=$(cat "$_cw_test_holder_dir/keepalive.pid")
  CW_HOLDER_LEASE_HEX=$(cat "$_cw_test_holder_dir/lease.hex")
}

_cw_test_reap_holder_sleep() {
  if [ -s "$_cw_test_holder_dir/sleep.pid" ]; then
    _cw_test_holder_sleep=$(cat "$_cw_test_holder_dir/sleep.pid")
    kill "$_cw_test_holder_sleep" 2> /dev/null || true
  fi
}

@test "SIGTERM after acquire clears the key" {
  _cw_test_start_holder
  kill -TERM "$CW_HOLDER_PID"
  wait "$CW_HOLDER_PID" 2> /dev/null || true
  _cw_test_reap_holder_sleep

  json=$(_cw_test_get_json /locks/certwarden)
  case $json in
    *'"value"'*)
      printf 'key still present: %s\n' "$json" >&2
      return 1
      ;;
  esac
}

@test "SIGKILL after acquire stops keepalive and lets the lease TTL fall" {
  _cw_test_start_holder
  kill -KILL "$CW_HOLDER_PID"
  wait "$CW_HOLDER_PID" 2> /dev/null || true
  _cw_test_reap_holder_sleep

  i=0
  while kill -0 "$CW_HOLDER_KEEPALIVE" 2> /dev/null; do
    i=$((i + 1))
    if [ "$i" -ge 40 ]; then
      printf 'keepalive %s still alive\n' "$CW_HOLDER_KEEPALIVE" >&2
      return 1
    fi
    sleep 0.05
  done

  ttl1=$(_cw_test_lease_ttl "$CW_HOLDER_LEASE_HEX")
  [ -n "$ttl1" ]
  sleep 2
  ttl2=$(_cw_test_lease_ttl "$CW_HOLDER_LEASE_HEX")
  [ -n "$ttl2" ]
  if [ "$ttl2" -ge "$ttl1" ]; then
    printf 'lease TTL did not fall: %s then %s\n' "$ttl1" "$ttl2" >&2
    return 1
  fi
}
