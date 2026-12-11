#!/usr/bin/env bats

setup() {
  unset ETCDCTL_ENDPOINTS
  unset ETCDCTL_DIAL_TIMEOUT
  unset ETCDCTL_COMMAND_TIMEOUT
  unset ETCD_LOCK_KEY
  unset ETCD_ENDPOINTS
  unset LOCK_BACKEND
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
}

teardown() {
  if [ -n "${CW_STUB:-}" ]; then
    rm -rf "$CW_STUB"
  fi
  if [ -n "${CW_ETCD_PID:-}" ]; then
    kill "$CW_ETCD_PID" 2> /dev/null || true
    wait "$CW_ETCD_PID" 2> /dev/null || true
  fi
  i=0
  while ss -ltn | grep -q '127.0.0.1:23792'; do
    i=$((i + 1))
    [ "$i" -lt 50 ] || break
    sleep 0.1
  done
  if [ -n "${CW_ETCD_DATA:-}" ]; then
    rm -rf "$CW_ETCD_DATA"
  fi
  if [ -n "${CW_HANG_PID:-}" ]; then
    kill "$CW_HANG_PID" 2> /dev/null || true
    wait "$CW_HANG_PID" 2> /dev/null || true
  fi
  if [ -n "${CW_HANG_OUT:-}" ]; then
    rm -f "$CW_HANG_OUT"
  fi
}

_cw_start_fail_etcd() {
  export ETCD_ENDPOINTS=http://127.0.0.1:23792
  CW_ETCD_BIN=$(sh "$CERTWARDEN_ROOT/tests/etcd_fixture.sh")
  export PATH="$CW_ETCD_BIN:$PATH"
  CW_ETCD_DATA=$(mktemp -d)
  etcd \
    --name default \
    --data-dir "$CW_ETCD_DATA" \
    --listen-client-urls http://127.0.0.1:23792 \
    --advertise-client-urls http://127.0.0.1:23792 \
    --listen-peer-urls http://127.0.0.1:23892 \
    --initial-advertise-peer-urls http://127.0.0.1:23892 \
    --initial-cluster default=http://127.0.0.1:23892 \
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
}

_cw_stub_etcdctl() {
  CW_STUB=$(mktemp -d)
  CW_STUB_ARGS=$CW_STUB/args
  cat > "$CW_STUB/etcdctl" << EOF
#!/bin/sh
printf '%s\n' "\$*" >> '$CW_STUB_ARGS'
exit 0
EOF
  chmod +x "$CW_STUB/etcdctl"
}

_cw_stub_was_not_called() {
  if [ -f "$CW_STUB_ARGS" ] && grep -F 'http://127.0.0.1:2379' "$CW_STUB_ARGS"; then
    printf 'stub saw the example endpoint\n' >&2
    return 1
  fi
  [ ! -s "$CW_STUB_ARGS" ]
}

@test "empty endpoints: run-cycle exits 2 and does not exec etcdctl" {
  _cw_stub_etcdctl

  run env -u ETCD_ENDPOINTS PATH="$CW_STUB:$PATH" "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
  _cw_stub_was_not_called

  run env ETCD_ENDPOINTS= PATH="$CW_STUB:$PATH" "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
  _cw_stub_was_not_called
}

@test "missing redis backend: run-cycle exits 2" {
  run env LOCK_BACKEND=redis "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
}

@test "apisix lock key: run-cycle exits 2 and does not exec etcdctl" {
  _cw_stub_etcdctl
  for key in /apisix /apisix/foo; do
    run env ETCD_ENDPOINTS=http://127.0.0.1:2379 ETCD_LOCK_KEY="$key" PATH="$CW_STUB:$PATH" \
      "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
    [ "$status" -eq 2 ]
    _cw_stub_was_not_called
  done
}

@test "apisix-other lock key: run-cycle exits 0 and leaves the key empty" {
  _cw_start_fail_etcd
  export ETCD_LOCK_KEY=/apisix-other
  run "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 0 ]

  json=$(etcdctl get /apisix-other \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s \
    --write-out=json)
  case $json in
    *'"value"'*)
      printf 'key still present: %s\n' "$json" >&2
      return 1
      ;;
  esac
}

@test "closed etcd port: run-cycle exits 2" {
  CW_ETCD_BIN=$(sh "$CERTWARDEN_ROOT/tests/etcd_fixture.sh")
  export PATH="$CW_ETCD_BIN:$PATH"
  export ETCD_ENDPOINTS=http://127.0.0.1:1
  run "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
}

@test "silent etcd accept: run-cycle exits 2 after the command limit" {
  CW_HANG_OUT=$(mktemp)
  python3 - "$CW_HANG_OUT" << 'PY' &
import socket
import sys

out = sys.argv[1]
server = socket.socket()
server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
server.bind(("127.0.0.1", 0))
server.listen(8)
with open(out, "w", encoding="ascii") as handle:
    handle.write("%s\n" % server.getsockname()[1])
held = []
while True:
    conn, _addr = server.accept()
    held.append(conn)
PY
  CW_HANG_PID=$!
  i=0
  port=
  while [ "$i" -lt 50 ]; do
    if [ -s "$CW_HANG_OUT" ]; then
      port=$(tr -d '[:space:]' < "$CW_HANG_OUT")
      break
    fi
    i=$((i + 1))
    sleep 0.05
  done
  [ -n "$port" ]

  CW_ETCD_BIN=$(sh "$CERTWARDEN_ROOT/tests/etcd_fixture.sh")
  export PATH="$CW_ETCD_BIN:$PATH"
  export ETCD_ENDPOINTS="http://127.0.0.1:$port"
  start=$(date +%s%N)
  run timeout 15 "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  end=$(date +%s%N)
  elapsed=$(((end - start) / 1000000))
  if [ "$status" -ne 2 ] || [ "$elapsed" -lt 4000 ] || [ "$elapsed" -ge 15000 ]; then
    printf 'status=%s elapsed_ms=%s\n' "$status" "$elapsed" >&2
  fi
  [ "$status" -eq 2 ]
  [ "$elapsed" -ge 4000 ]
  [ "$elapsed" -lt 15000 ]
}

@test "hung txn: run-cycle exits 2 inside the outer limit" {
  CW_STUB=$(mktemp -d)
  cat > "$CW_STUB/etcdctl" << 'EOF'
#!/bin/sh
has_lease=0
has_grant=0
has_txn=0
for arg in "$@"; do
  case "$arg" in
    *lease*) has_lease=1 ;;
  esac
  case "$arg" in
    *grant*) has_grant=1 ;;
  esac
  case "$arg" in
    *txn*) has_txn=1 ;;
  esac
done
if [ "$has_lease" -eq 1 ] && [ "$has_grant" -eq 1 ]; then
  printf '%s\n' '{"ID":1,"TTL":1200}'
  exit 0
fi
if [ "$has_txn" -eq 1 ]; then
  exec sleep 30
fi
exit 1
EOF
  chmod +x "$CW_STUB/etcdctl"

  start=$(date +%s%N)
  run timeout 15 env -u ETCD_LOCK_KEY ETCD_ENDPOINTS=http://127.0.0.1:9 PATH="$CW_STUB:$PATH" \
    "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  end=$(date +%s%N)
  elapsed=$(((end - start) / 1000000))
  if [ "$status" -ne 2 ] || [ "$elapsed" -lt 4000 ] || [ "$elapsed" -ge 15000 ]; then
    printf 'status=%s elapsed_ms=%s\n' "$status" "$elapsed" >&2
  fi
  [ "$status" -eq 2 ]
  [ "$elapsed" -ge 4000 ]
  [ "$elapsed" -lt 15000 ]
}

@test "usage errors exit 1" {
  run "$CERTWARDEN_ROOT/bin/certwarden"
  [ "$status" -eq 1 ]
  run "$CERTWARDEN_ROOT/bin/certwarden" nope
  [ "$status" -eq 1 ]
}
