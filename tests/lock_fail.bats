#!/usr/bin/env bats

setup() {
  unset ETCDCTL_ENDPOINTS
  unset ETCDCTL_DIAL_TIMEOUT
  unset ETCDCTL_COMMAND_TIMEOUT
  unset CERTWARDEN_ETCD_LOCK_KEY
  unset CERTWARDEN_ETCD_ENDPOINTS
  unset CERTWARDEN_LOCK_BACKEND
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/lock_etcd.sh"
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/deploy_admin.sh"
  cw_test_admin_start
  cw_test_admin_respond_serving_cert
  CERTWARDEN_DOMAINS=example.com
  export CERTWARDEN_DOMAINS
}

teardown() {
  if [ -n "${CW_STUB:-}" ]; then
    rm -rf "$CW_STUB"
  fi
  cw_test_admin_stop
  cw_test_etcd_stop
  if [ -n "${CW_HANG_PID:-}" ]; then
    kill "$CW_HANG_PID" 2> /dev/null || true
    wait "$CW_HANG_PID" 2> /dev/null || true
  fi
  if [ -n "${CW_HANG_OUT:-}" ]; then
    rm -f "$CW_HANG_OUT"
  fi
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

  run env -u CERTWARDEN_ETCD_ENDPOINTS PATH="$CW_STUB:$PATH" "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
  _cw_stub_was_not_called

  run env CERTWARDEN_ETCD_ENDPOINTS= PATH="$CW_STUB:$PATH" "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
  _cw_stub_was_not_called
}

@test "missing redis backend: run-cycle exits 2" {
  run env CERTWARDEN_LOCK_BACKEND=redis "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
}

@test "apisix lock key: run-cycle exits 2 and does not exec etcdctl" {
  _cw_stub_etcdctl
  for key in /apisix /apisix/foo; do
    run env CERTWARDEN_ETCD_ENDPOINTS=http://127.0.0.1:2379 CERTWARDEN_ETCD_LOCK_KEY="$key" PATH="$CW_STUB:$PATH" \
      "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
    [ "$status" -eq 2 ]
    _cw_stub_was_not_called
  done
}

@test "issued namespace lock key: run-cycle exits 2 and does not exec etcdctl" {
  _cw_stub_etcdctl
  for key in /certwarden/issued /certwarden/issued/1; do
    run env CERTWARDEN_ETCD_ENDPOINTS=http://127.0.0.1:2379 CERTWARDEN_ETCD_LOCK_KEY="$key" PATH="$CW_STUB:$PATH" \
      "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
    [ "$status" -eq 2 ]
    _cw_stub_was_not_called
  done
}

@test "newline lock key: run-cycle exits 2 and does not exec etcdctl" {
  _cw_stub_etcdctl
  key=$(printf 'line1\nline2')
  run env CERTWARDEN_ETCD_ENDPOINTS=http://127.0.0.1:2379 CERTWARDEN_ETCD_LOCK_KEY="$key" PATH="$CW_STUB:$PATH" \
    "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
  _cw_stub_was_not_called
}

@test "apisix-other lock key: run-cycle exits 0 and leaves the key empty" {
  cw_test_etcd_start 23792 23892
  export CERTWARDEN_ETCD_LOCK_KEY=/apisix-other
  run "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 0 ]

  json=$(_cw_test_get_json /apisix-other)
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
  export CERTWARDEN_ETCD_ENDPOINTS=http://127.0.0.1:1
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
  export CERTWARDEN_ETCD_ENDPOINTS="http://127.0.0.1:$port"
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
  run timeout 15 env -u CERTWARDEN_ETCD_LOCK_KEY CERTWARDEN_ETCD_ENDPOINTS=http://127.0.0.1:9 PATH="$CW_STUB:$PATH" \
    "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  end=$(date +%s%N)
  elapsed=$(((end - start) / 1000000))
  if [ "$status" -ne 2 ] || [ "$elapsed" -lt 4000 ] || [ "$elapsed" -ge 5000 ]; then
    printf 'status=%s elapsed_ms=%s\n' "$status" "$elapsed" >&2
  fi
  [ "$status" -eq 2 ]
  [ "$elapsed" -ge 4000 ]
  [ "$elapsed" -lt 5000 ]
}

@test "keepalive exits immediately: run-cycle exits 2 after release" {
  CW_STUB=$(mktemp -d)
  cat > "$CW_STUB/etcdctl" << 'EOF'
#!/bin/sh
case " $* " in
  *' keep-alive '*) exit 0 ;;
  *' grant '*) printf '%s\n' '{"ID":1,"TTL":1200}'; exit 0 ;;
  *' txn '*) printf '%s\n' '{"succeeded":true}'; exit 0 ;;
  *' revoke '*) exit 0 ;;
esac
exit 1
EOF
  chmod +x "$CW_STUB/etcdctl"

  run env -u CERTWARDEN_ETCD_LOCK_KEY CERTWARDEN_ETCD_ENDPOINTS=http://127.0.0.1:9 PATH="$CW_STUB:$PATH" \
    "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
}

@test "usage errors exit 1" {
  run "$CERTWARDEN_ROOT/bin/certwarden"
  [ "$status" -eq 1 ]
  run "$CERTWARDEN_ROOT/bin/certwarden" nope
  [ "$status" -eq 1 ]
}
