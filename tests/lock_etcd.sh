#!/bin/sh

cw_test_etcd_start() {
  CW_ETCD_PORT=$1
  _cw_test_peer=$2
  CERTWARDEN_ETCD_ENDPOINTS="http://127.0.0.1:$CW_ETCD_PORT"
  export CERTWARDEN_ETCD_ENDPOINTS
  CW_ETCD_BIN=$(sh "$CERTWARDEN_ROOT/tests/etcd_fixture.sh")
  export PATH="$CW_ETCD_BIN:$PATH"
  CW_ETCD_DATA=$(mktemp -d)
  etcd \
    --name default \
    --data-dir "$CW_ETCD_DATA" \
    --listen-client-urls "$CERTWARDEN_ETCD_ENDPOINTS" \
    --advertise-client-urls "$CERTWARDEN_ETCD_ENDPOINTS" \
    --listen-peer-urls "http://127.0.0.1:$_cw_test_peer" \
    --initial-advertise-peer-urls "http://127.0.0.1:$_cw_test_peer" \
    --initial-cluster "default=http://127.0.0.1:$_cw_test_peer" \
    --initial-cluster-state new \
    --initial-cluster-token certwarden-test \
    > "$CW_ETCD_DATA/etcd.log" 2>&1 &
  CW_ETCD_PID=$!
  i=0
  until etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" --dial-timeout=1s --command-timeout=4s endpoint health > /dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -gt 50 ]; then
      printf 'etcd did not become ready\n' >&2
      cat "$CW_ETCD_DATA/etcd.log" >&2 || true
      return 1
    fi
    sleep 0.1
  done
}

cw_test_etcd_stop() {
  if [ -n "${_cw_etcd_watchdog_pid:-}" ]; then
    kill "$_cw_etcd_watchdog_pid" 2> /dev/null || true
    wait "$_cw_etcd_watchdog_pid" 2> /dev/null || true
  fi
  if [ -n "${_cw_etcd_keepalive_pid:-}" ]; then
    kill "$_cw_etcd_keepalive_pid" 2> /dev/null || true
    wait "$_cw_etcd_keepalive_pid" 2> /dev/null || true
  fi
  if [ -n "${CW_ETCD_PID:-}" ]; then
    kill "$CW_ETCD_PID" 2> /dev/null || true
    wait "$CW_ETCD_PID" 2> /dev/null || true
  fi
  if [ -n "${CW_ETCD_PORT:-}" ]; then
    i=0
    while ss -ltn | grep -q "127.0.0.1:$CW_ETCD_PORT"; do
      i=$((i + 1))
      [ "$i" -lt 50 ] || break
      sleep 0.1
    done
  fi
  if [ -n "${CW_ETCD_DATA:-}" ]; then
    rm -rf "$CW_ETCD_DATA"
  fi
}

_cw_test_get_json() {
  etcdctl get "$1" \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s \
    --write-out=json
}

_cw_test_decoded() {
  _cw_test_json=$(_cw_test_get_json "$1")
  _cw_test_b64=$(_cw_etcd_value_b64 "$_cw_test_json")
  [ -n "$_cw_test_b64" ]
  printf '%s' "$_cw_test_b64" | base64 -d
}

_cw_test_lease_ttl() {
  etcdctl lease timetolive "$1" \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s |
    sed -n 's/.*remaining(\([0-9][0-9]*\)s).*/\1/p'
}
