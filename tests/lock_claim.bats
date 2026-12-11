#!/usr/bin/env bats

setup() {
  unset ETCDCTL_ENDPOINTS
  unset ETCDCTL_DIAL_TIMEOUT
  unset ETCDCTL_COMMAND_TIMEOUT
  unset ETCD_LOCK_KEY
  export ETCD_ENDPOINTS=http://127.0.0.1:23790
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  CW_ETCD_BIN=$(sh "$CERTWARDEN_ROOT/tests/etcd_fixture.sh")
  export PATH="$CW_ETCD_BIN:$PATH"
  CW_ETCD_DATA=$(mktemp -d)
  etcd \
    --name default \
    --data-dir "$CW_ETCD_DATA" \
    --listen-client-urls http://127.0.0.1:23790 \
    --advertise-client-urls http://127.0.0.1:23790 \
    --listen-peer-urls http://127.0.0.1:23890 \
    --initial-advertise-peer-urls http://127.0.0.1:23890 \
    --initial-cluster default=http://127.0.0.1:23890 \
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
  while ss -ltn | grep -q '127.0.0.1:23790'; do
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

@test "empty key: acquire stores this cycle marker on a 1200s lease" {
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]

  host=$(uname -n | tr -c 'A-Za-z0-9._-' '_')
  decoded=$(_cw_test_decoded /locks/certwarden)
  case $decoded in
    *'
'*)
      printf 'marker is not one line: %s\n' "$decoded" >&2
      return 1
      ;;
  esac
  case $decoded in
    "$host $$ "*) ;;
    *)
      printf 'marker %s does not start with host and pid\n' "$decoded" >&2
      return 1
      ;;
  esac
  rest=${decoded#"$host $$ "}
  case $rest in
    '' | *' '*)
      printf 'marker %s does not have one trailing field\n' "$decoded" >&2
      return 1
      ;;
  esac

  json=$(_cw_test_get_json /locks/certwarden)
  lease_dec=$(printf '%s' "$json" | tr -d '[:space:]' | sed -n 's/.*"lease":\([0-9][0-9]*\).*/\1/p')
  [ -n "$lease_dec" ]
  lease_hex=$(printf '%x' "$lease_dec")
  ttl=$(etcdctl lease timetolive "$lease_hex" \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s)
  case $ttl in
    *'TTL(1200s)'*) ;;
    *)
      printf 'lease timetolive: %s\n' "$ttl" >&2
      return 1
      ;;
  esac

  pid=$_cw_etcd_keepalive_pid
  [ -n "$pid" ]
  kill -0 "$pid"

  i=0
  cmdline=
  while [ "$i" -lt 50 ]; do
    if [ -r "/proc/$pid/cmdline" ]; then
      cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline")
      case $cmdline in
        *keep-alive*) break ;;
      esac
    fi
    i=$((i + 1))
    sleep 0.05
  done
  case $cmdline in
    *keep-alive*) ;;
    *)
      printf 'cmdline missing keep-alive: %s\n' "$cmdline" >&2
      return 1
      ;;
  esac
  case $cmdline in
    *"$ETCD_ENDPOINTS"*) ;;
    *)
      printf 'cmdline missing endpoint: %s\n' "$cmdline" >&2
      return 1
      ;;
  esac
  case $cmdline in
    *command-timeout*)
      printf 'cmdline has command-timeout: %s\n' "$cmdline" >&2
      return 1
      ;;
  esac
  case $cmdline in
    *--user*)
      printf 'cmdline has --user: %s\n' "$cmdline" >&2
      return 1
      ;;
  esac
  case $cmdline in
    *--password*)
      printf 'cmdline has --password: %s\n' "$cmdline" >&2
      return 1
      ;;
  esac
  case $cmdline in
    *--cert*)
      printf 'cmdline has --cert: %s\n' "$cmdline" >&2
      return 1
      ;;
  esac

  status=0
  cw_lock_hold || status=$?
  [ "$status" -eq 0 ]
}

@test "run-cycle exits 0 and the key and keepalive are gone" {
  run "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 0 ]

  json=$(_cw_test_get_json /locks/certwarden)
  case $json in
    *'"value"'*)
      printf 'key still present: %s\n' "$json" >&2
      return 1
      ;;
  esac

  i=0
  found=1
  while [ "$i" -lt 20 ]; do
    found=0
    for cmd in /proc/[0-9]*/cmdline; do
      [ -r "$cmd" ] || continue
      line=$(tr '\0' ' ' < "$cmd" 2> /dev/null || true)
      case $line in
        *keep-alive*)
          found=1
          ;;
      esac
    done
    [ "$found" -eq 0 ] && break
    i=$((i + 1))
    sleep 0.05
  done
  [ "$found" -eq 0 ]
}

@test "occupied key: run-cycle exits 0 and leaves the marker bytes" {
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]
  before=$(_cw_test_decoded /locks/certwarden)

  run "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 0 ]

  after=$(_cw_test_decoded /locks/certwarden)
  [ "$after" = "$before" ]
}

@test "second acquire returns 1 and leaves the lease and marker" {
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]
  pid=$_cw_etcd_keepalive_pid
  before=$(_cw_test_decoded /locks/certwarden)
  list=$(etcdctl lease list \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s)
  lines=$(printf '%s\n' "$list" | wc -l | tr -d ' ')

  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 1 ]
  kill -0 "$pid"
  after=$(_cw_test_decoded /locks/certwarden)
  [ "$after" = "$before" ]
  list2=$(etcdctl lease list \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s)
  lines2=$(printf '%s\n' "$list2" | wc -l | tr -d ' ')
  [ "$lines2" = "$lines" ]
}

@test "release without acquire returns 0 and does not call etcd" {
  stub=$(mktemp -d)
  sentinel=$stub/called
  cat > "$stub/etcdctl" << EOF
#!/bin/sh
printf '%s\n' called > '$sentinel'
exit 99
EOF
  chmod +x "$stub/etcdctl"
  status=0
  PATH="$stub:$PATH" timeout 1 sh -c '
    CERTWARDEN_ROOT=$1
    export CERTWARDEN_ROOT
    ETCD_ENDPOINTS=http://127.0.0.1:1
    export ETCD_ENDPOINTS
    # shellcheck disable=SC1091
    . "$CERTWARDEN_ROOT/lib/common.sh"
    # shellcheck disable=SC1091
    . "$CERTWARDEN_ROOT/lib/lock.sh"
    # shellcheck disable=SC1091
    . "$CERTWARDEN_ROOT/plugins/lock/etcd.sh"
    cw_lock_release
  ' sh "$CERTWARDEN_ROOT" || status=$?
  called=0
  [ ! -e "$sentinel" ] || called=1
  rm -rf "$stub"
  [ "$status" -eq 0 ]
  [ "$called" -eq 0 ]
}

_cw_test_put() {
  etcdctl put "$1" "$2" \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s
}

_cw_test_del() {
  etcdctl del "$1" \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s
}

@test "release keeps another cycle value and accepts a missing lease" {
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]
  pid=$_cw_etcd_keepalive_pid
  _cw_test_put /locks/certwarden other-cycle

  status=0
  cw_lock_release || status=$?
  [ "$status" -eq 0 ]
  [ "$(_cw_test_decoded /locks/certwarden)" = "other-cycle" ]
  if kill -0 "$pid" 2> /dev/null; then
    printf 'keepalive %s still alive\n' "$pid" >&2
    return 1
  fi

  _cw_test_del /locks/certwarden
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]
  json=$(_cw_test_get_json /locks/certwarden)
  lease_dec=$(printf '%s' "$json" | tr -d '[:space:]' | sed -n 's/.*"lease":\([0-9][0-9]*\).*/\1/p')
  lease_hex=$(printf '%x' "$lease_dec")
  etcdctl lease revoke "$lease_hex" \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s > /dev/null

  status=0
  cw_lock_release || status=$?
  [ "$status" -eq 0 ]
}

@test "acquire returns 1 when occupied and 2 when the txn result is unusable" {
  stub=$(mktemp -d)
  log=$stub/log
  cat > "$stub/etcdctl" << 'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$CW_STUB_LOG"
case " $* " in
  *' keep-alive '*)
    exit 0
    ;;
  *' grant '*)
    printf '%s\n' '{"ID":1,"TTL":1200}'
    exit 0
    ;;
  *' txn '*)
    case ${CW_STUB_TXN:-false} in
      empty)
        printf '%s\n' '{}'
        exit 0
        ;;
      fail)
        exit 1
        ;;
      *)
        printf '%s\n' '{"succeeded":false}'
        exit 0
        ;;
    esac
    ;;
  *' revoke '*)
    printf '%s\n' 'revoke failed' >&2
    exit 1
    ;;
esac
exit 1
EOF
  chmod +x "$stub/etcdctl"

  : > "$log"
  status=0
  PATH="$stub:$PATH" CW_STUB_LOG="$log" CW_STUB_TXN=false cw_lock_acquire || status=$?
  [ "$status" -eq 1 ]
  if grep -q 'keep-alive' "$log"; then
    printf 'keep-alive ran: %s\n' "$(cat "$log")" >&2
    rm -rf "$stub"
    return 1
  fi

  status=0
  PATH="$stub:$PATH" CW_STUB_LOG="$log" CW_STUB_TXN=empty cw_lock_acquire || status=$?
  [ "$status" -eq 2 ]

  status=0
  PATH="$stub:$PATH" CW_STUB_LOG="$log" CW_STUB_TXN=fail cw_lock_acquire || status=$?
  [ "$status" -eq 2 ]
  rm -rf "$stub"
}

@test "lock key defaults to /locks/certwarden and honors ETCD_LOCK_KEY" {
  unset ETCD_LOCK_KEY
  _cw_test_del /locks/certwarden
  _cw_test_del /locks/certwarden-alt

  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]
  [ -n "$(_cw_test_decoded /locks/certwarden)" ]
  status=0
  cw_lock_release || status=$?
  [ "$status" -eq 0 ]

  ETCD_LOCK_KEY=/locks/certwarden-alt
  export ETCD_LOCK_KEY
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]
  [ -n "$(_cw_test_decoded /locks/certwarden-alt)" ]
  json=$(_cw_test_get_json /locks/certwarden)
  case $json in
    *'"value"'*)
      printf 'default key was written: %s\n' "$json" >&2
      return 1
      ;;
  esac
}

@test "implementation does not call etcdctl lock" {
  cd "$CERTWARDEN_ROOT"
  if grep -R -n -F 'etcdctl lock' bin lib plugins; then
    return 1
  fi
}
