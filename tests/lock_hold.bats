#!/usr/bin/env bats

setup() {
  unset ETCDCTL_ENDPOINTS
  unset ETCDCTL_DIAL_TIMEOUT
  unset ETCDCTL_COMMAND_TIMEOUT
  unset ETCD_LOCK_KEY
  export ETCD_ENDPOINTS=http://127.0.0.1:23791
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  CW_ETCD_BIN=$(sh "$CERTWARDEN_ROOT/tests/etcd_fixture.sh")
  export PATH="$CW_ETCD_BIN:$PATH"
  CW_ETCD_DATA=$(mktemp -d)
  etcd \
    --name default \
    --data-dir "$CW_ETCD_DATA" \
    --listen-client-urls http://127.0.0.1:23791 \
    --advertise-client-urls http://127.0.0.1:23791 \
    --listen-peer-urls http://127.0.0.1:23891 \
    --initial-advertise-peer-urls http://127.0.0.1:23891 \
    --initial-cluster default=http://127.0.0.1:23891 \
    --initial-cluster-state new \
    --initial-cluster-token certwarden-test \
    > "$CW_ETCD_DATA/etcd.log" 2>&1 &
  CW_ETCD_PID=$!
  i=0
  until etcdctl --endpoints="$ETCD_ENDPOINTS" --dial-timeout=1s --command-timeout=4s endpoint health > /dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -gt 50 ]; then
      printf 'etcd did not become ready\n' >&2
      cat "$CW_ETCD_DATA/etcd.log" >&2 || true
      return 1
    fi
    sleep 0.1
  done
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/lib/common.sh"
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/lib/lock.sh"
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/plugins/lock/etcd.sh"
}

teardown() {
  if [ -n "${_cw_etcd_keepalive_pid:-}" ]; then
    kill "$_cw_etcd_keepalive_pid" 2> /dev/null || true
    wait "$_cw_etcd_keepalive_pid" 2> /dev/null || true
  fi
  if [ -n "${CW_ETCD_PID:-}" ]; then
    kill "$CW_ETCD_PID" 2> /dev/null || true
    wait "$CW_ETCD_PID" 2> /dev/null || true
  fi
  i=0
  while ss -ltn | grep -q '127.0.0.1:23791'; do
    i=$((i + 1))
    [ "$i" -lt 50 ] || break
    sleep 0.1
  done
  if [ -n "${CW_ETCD_DATA:-}" ]; then
    rm -rf "$CW_ETCD_DATA"
  fi
}

_cw_test_get_json() {
  etcdctl get "$1" \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s \
    --write-out=json
}

_cw_test_decoded() {
  json=$(_cw_test_get_json "$1")
  b64=$(printf '%s' "$json" | tr -d '\n' | sed -n 's/.*"value"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  [ -n "$b64" ]
  printf '%s' "$b64" | base64 -d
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
  t0=$(date +%s%N)
  cw_lock_acquire || status=$?
  t1=$(date +%s%N)
  alive=0
  kill -0 "$_cw_etcd_keepalive_pid" 2>/dev/null && alive=1
  printf 'DEBUG acquire status=%s pid=%s alive=%s ms=%s\n' "$status" "${_cw_etcd_keepalive_pid:-}" "$alive" "$(( (t1 - t0) / 1000000 ))" >&2
  [ "$status" -eq 0 ]

  kill "$_cw_etcd_keepalive_pid"

  hold=0
  cw_lock_hold || hold=$?
  release=0
  t2=$(date +%s%N)
  cw_lock_release || release=$?
  t3=$(date +%s%N)
  printf 'DEBUG hold=%s release=%s release_ms=%s rc=%s succeeded=%s revoke_rc=%s out=%s revoke_out=%s\n' \
    "$hold" "$release" "$(( (t3 - t2) / 1000000 ))" "${_cw_etcd_rc:-}" "${_cw_etcd_succeeded-unset}" \
    "${_cw_etcd_revoke_rc:-}" "${_cw_etcd_out:-}" "${_cw_etcd_revoke_out:-}" >&2
  if [ "$release" -ne 0 ]; then
    printf 'DEBUG etcd log:\n' >&2
    cat "$CW_ETCD_DATA/etcd.log" >&2 || true
  fi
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
