#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  unset ETCDCTL_ENDPOINTS
  unset ETCDCTL_DIAL_TIMEOUT
  unset ETCDCTL_COMMAND_TIMEOUT
  unset ETCDCTL_USER
  unset ETCDCTL_PASSWORD
  unset ETCDCTL_CERT
  unset ETCDCTL_KEY
  unset ETCDCTL_CACERT
  unset ETCDCTL_AUTH_JWT_TOKEN
  unset CERTWARDEN_ETCD_LOCK_KEY
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/lock_etcd.sh"
  cw_test_etcd_start 23790 23890
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/deploy_admin.sh"
  cw_test_admin_start
  cw_test_admin_respond_serving_cert
  CERTWARDEN_DOMAINS=example.com
  export CERTWARDEN_DOMAINS
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/lib/common.sh"
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/lib/lock.sh"
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/plugins/lock/etcd.sh"
}

teardown() {
  cw_test_admin_stop
  cw_test_etcd_stop
}

@test "empty key: acquire stores this Cycle marker on a 1200s lease" {
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]

  host=$(uname -n | tr -d '\n' | tr -c 'A-Za-z0-9._-' '_')
  case $host in
    *_)
      raw_host=$(uname -n)
      case $raw_host in
        *_) ;;
        *)
          printf 'host %s ends with _ but uname -n is %s\n' "$host" "$raw_host" >&2
          return 1
          ;;
      esac
      ;;
  esac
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
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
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
    *"$CERTWARDEN_ETCD_ENDPOINTS"*) ;;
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

@test "점유 key: run-cycle exits 0, logs 점유, and leaves the marker bytes" {
  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]
  before=$(_cw_test_decoded /locks/certwarden)

  run --separate-stderr "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 0 ]
  case $stderr in
    *점유*) ;;
    *)
      printf 'stderr missing 점유: %s\n' "$stderr" >&2
      return 1
      ;;
  esac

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
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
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
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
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
    CERTWARDEN_ETCD_ENDPOINTS=http://127.0.0.1:1
    export CERTWARDEN_ETCD_ENDPOINTS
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
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s
}

_cw_test_del() {
  etcdctl del "$1" \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s
}

@test "release keeps another Cycle value and accepts a missing lease" {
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
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s > /dev/null

  status=0
  cw_lock_release || status=$?
  [ "$status" -eq 0 ]
}

@test "acquire returns 1 when 점유 and 2 when the txn result is unusable" {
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
      header)
        printf '%s\n' '{"header":{"revision":"1"}}'
        exit 0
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

  : > "$log"
  status=0
  PATH="$stub:$PATH" CW_STUB_LOG="$log" CW_STUB_TXN=header cw_lock_acquire || status=$?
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

@test "lock key defaults to /locks/certwarden and honors CERTWARDEN_ETCD_LOCK_KEY" {
  unset CERTWARDEN_ETCD_LOCK_KEY
  _cw_test_del /locks/certwarden
  _cw_test_del /locks/certwarden-alt

  status=0
  cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]
  [ -n "$(_cw_test_decoded /locks/certwarden)" ]
  status=0
  cw_lock_release || status=$?
  [ "$status" -eq 0 ]

  CERTWARDEN_ETCD_LOCK_KEY=/locks/certwarden-alt
  export CERTWARDEN_ETCD_LOCK_KEY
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

@test "lock key with a space: run-cycle exits 0 and leaves the key empty" {
  CERTWARDEN_ETCD_LOCK_KEY='/locks/cert warden'
  export CERTWARDEN_ETCD_LOCK_KEY

  run "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 0 ]

  json=$(_cw_test_get_json '/locks/cert warden')
  case $json in
    *'"value"'*)
      printf 'key still present: %s\n' "$json" >&2
      return 1
      ;;
  esac
}

@test "client auth env is not passed to etcdctl" {
  stub=$(mktemp -d)
  leak=$stub/leak
  cat > "$stub/etcdctl" << 'EOF'
#!/bin/sh
if env | grep -q -E '^ETCDCTL_(USER|PASSWORD|CERT|KEY|AUTH_JWT_TOKEN)='; then
  printf '%s\n' leaked >> "$CW_STUB_LEAK"
  exit 99
fi
case " $* " in
  *' keep-alive '*) exit 0 ;;
  *' grant '*) printf '%s\n' '{"ID":1,"TTL":1200}'; exit 0 ;;
  *' txn '*) printf '%s\n' '{"succeeded":true}'; exit 0 ;;
  *' revoke '*) exit 0 ;;
esac
exit 1
EOF
  chmod +x "$stub/etcdctl"

  status=0
  PATH="$stub:$PATH" CW_STUB_LEAK="$leak" \
    ETCDCTL_USER=user ETCDCTL_PASSWORD=pass ETCDCTL_CERT=cert \
    ETCDCTL_KEY=key ETCDCTL_AUTH_JWT_TOKEN=jwt \
    cw_lock_acquire || status=$?
  [ "$status" -eq 0 ]
  if [ -n "${_cw_etcd_keepalive_pid:-}" ]; then
    wait "$_cw_etcd_keepalive_pid" 2> /dev/null || true
  fi
  if [ -e "$leak" ]; then
    printf 'etcdctl saw client auth env: %s\n' "$(cat "$leak")" >&2
    rm -rf "$stub"
    return 1
  fi

  status=0
  cw_lock_release || status=$?
  [ "$status" -eq 0 ]
  rm -rf "$stub"
}

@test "implementation does not call etcdctl lock" {
  cd "$CERTWARDEN_ROOT"
  if grep -R -n -F 'etcdctl lock' bin lib plugins; then
    return 1
  fi
}
