#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  unset CERTWARDEN_ETCD_LOCK_KEY
  unset CERTWARDEN_ACME_ACCOUNT_EMAIL CERTWARDEN_ACME_SERVER CERTWARDEN_ACME_DNS_HOOK CERTWARDEN_ACME_DNS_SLEEP CERTWARDEN_ACME_CA_BUNDLE CERTWARDEN_ACME_LOG_FILE
  unset ACCOUNT_EMAIL
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/lock_etcd.sh"
  cw_test_etcd_start 23794 23894
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/deploy_admin.sh"
  cw_test_admin_start
  CERTWARDEN_DOMAINS=example.com
  CERTWARDEN_RENEW_THRESHOLD_DAYS=30
  CERTWARDEN_APISIX_SNIS=
  export CERTWARDEN_DOMAINS CERTWARDEN_RENEW_THRESHOLD_DAYS CERTWARDEN_APISIX_SNIS

  CW_CYCLE_TMP=$BATS_TEST_TMPDIR/cycle
  CW_ACME_SENTINEL=$CW_CYCLE_TMP/acme-called
  export CW_ACME_SENTINEL
  mkdir -p "$CW_CYCLE_TMP/bin"
  cat > "$CW_CYCLE_TMP/bin/acme.sh" << 'EOF'
#!/bin/sh
printf '%s\n' called > "$CW_ACME_SENTINEL"
exit 99
EOF
  chmod +x "$CW_CYCLE_TMP/bin/acme.sh"
  PATH="$CW_CYCLE_TMP/bin:$PATH"
  export PATH
}

teardown() {
  cw_test_admin_stop
  cw_test_etcd_stop
}

cw_test_lock_is_clear() {
  _cw_test_lock_json=$(_cw_test_get_json /locks/certwarden)
  case $_cw_test_lock_json in
    *'"value"'*) return 1 ;;
    *) return 0 ;;
  esac
}

cw_test_events() {
  printf '%s\n' "$1" | grep -F CERTWARDEN_EVENT || true
}

cw_test_fake_acme_success() {
  cat > "$CW_CYCLE_TMP/bin/acme.sh" << 'EOF'
#!/bin/sh
printf '%s\n' called > "$CW_ACME_SENTINEL"
key=
fullchain=
while [ "$#" -gt 0 ]; do
  case $1 in
    --key-file)
      key=$2
      shift 2
      ;;
    --fullchain-file)
      fullchain=$2
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done
[ -n "$key" ] && [ -n "$fullchain" ] || exit 2
printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key"
printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain"
exit 0
EOF
  chmod +x "$CW_CYCLE_TMP/bin/acme.sh"
}

cw_test_fake_acme_steal_lock() {
  cat > "$CW_CYCLE_TMP/bin/acme.sh" << 'EOF'
#!/bin/sh
printf '%s\n' called > "$CW_ACME_SENTINEL"
key=
fullchain=
while [ "$#" -gt 0 ]; do
  case $1 in
    --key-file)
      key=$2
      shift 2
      ;;
    --fullchain-file)
      fullchain=$2
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done
[ -n "$key" ] && [ -n "$fullchain" ] || exit 2
printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key"
printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain"
etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
  --dial-timeout=1s --command-timeout=4s \
  put /locks/certwarden other-cycle > /dev/null
exit 0
EOF
  chmod +x "$CW_CYCLE_TMP/bin/acme.sh"
}

cw_test_fake_acme_failure() {
  cw_test_admin_respond 404 '{"error":"missing"}'
  CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test
  CERTWARDEN_ACME_SERVER=https://pebble:14000/dir
  CW_ACME_HEADERS=$CW_CYCLE_TMP/acme-headers
  export CERTWARDEN_ACME_ACCOUNT_EMAIL CERTWARDEN_ACME_SERVER CW_ACME_HEADERS
  cat > "$CW_CYCLE_TMP/bin/acme.sh" << 'EOF'
#!/bin/sh
printf '%s\n' called > "$CW_ACME_SENTINEL"
[ ! -e "$CW_ACME_HEADERS" ] || cat "$CW_ACME_HEADERS" > "$HTTP_HEADER"
[ -z "$LOG_FILE" ] || printf 'level %s\n' "$LOG_LEVEL" >> "$LOG_FILE"
exit 7
EOF
}

@test "run-cycle: keep needs no ACME settings and calls no ACME" {
  cw_test_admin_respond_serving_cert

  run bin/certwarden run-cycle
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$CW_ACME_SENTINEL" ]
  [ -z "$(cw_test_admin_put_requests)" ]
  cw_test_lock_is_clear
}

@test "run-cycle: issue fails before ACME when the account email is missing" {
  cw_test_admin_respond 404 '{"error":"missing"}'
  CERTWARDEN_ACME_SERVER=https://pebble:14000/dir
  export CERTWARDEN_ACME_SERVER

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ ! -e "$CW_ACME_SENTINEL" ]
  [ -z "$(cw_test_admin_put_requests)" ]
  cw_test_lock_is_clear
}

@test "run-cycle: issue fails before ACME when the server is missing" {
  cw_test_admin_respond 404 '{"error":"missing"}'
  CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test
  export CERTWARDEN_ACME_ACCOUNT_EMAIL

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ ! -e "$CW_ACME_SENTINEL" ]
  [ -z "$(cw_test_admin_put_requests)" ]
  cw_test_lock_is_clear
}

@test "run-cycle: issue writes the issued copy and then the SSL resource" {
  cw_test_fake_acme_success
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 200 '{"value":{}}'
  CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test
  CERTWARDEN_ACME_SERVER=https://pebble:14000/dir
  CERTWARDEN_ACME_DNS_HOOK=dns_challtestsrv
  export CERTWARDEN_ACME_ACCOUNT_EMAIL CERTWARDEN_ACME_SERVER CERTWARDEN_ACME_DNS_HOOK

  run bin/certwarden run-cycle
  [ "$status" -eq 0 ]
  [ -e "$CW_ACME_SENTINEL" ]
  cw_test_lock_is_clear

  issued=$(cw_test_issued_json 1)
  printf '%s' "$issued" | jq -e '
    (.key | length) > 0
    and (.fullchain | length) > 0
    and (.recorded_at | type) == "number"
  ' > /dev/null
  put=$(cw_test_admin_put_requests)
  printf '%s' "$put" | jq -e '.body | fromjson | .snis == ["example.com"]' > /dev/null
}

@test "run-cycle: renew writes the issued copy and then the SSL resource" {
  cw_test_fake_acme_success
  cw_test_admin_respond_serving_cert
  cw_test_admin_respond_put 200 '{"value":{}}'
  CERTWARDEN_RENEW_THRESHOLD_DAYS=99999
  CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test
  CERTWARDEN_ACME_SERVER=https://pebble:14000/dir
  CERTWARDEN_ACME_DNS_HOOK=dns_challtestsrv
  export CERTWARDEN_RENEW_THRESHOLD_DAYS CERTWARDEN_ACME_ACCOUNT_EMAIL CERTWARDEN_ACME_SERVER CERTWARDEN_ACME_DNS_HOOK

  run bin/certwarden run-cycle
  [ "$status" -eq 0 ]
  [ -e "$CW_ACME_SENTINEL" ]
  cw_test_lock_is_clear

  issued=$(cw_test_issued_json 1)
  printf '%s' "$issued" | jq -e '(.fullchain | length) > 0' > /dev/null
  put=$(cw_test_admin_put_requests)
  printf '%s' "$put" | jq -e '.body | fromjson | .cert | length > 0' > /dev/null
}

@test "run-cycle: losing the lock during ACME writes neither store" {
  cw_test_fake_acme_steal_lock
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 200 '{"value":{}}'
  CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test
  CERTWARDEN_ACME_SERVER=https://pebble:14000/dir
  CERTWARDEN_ACME_DNS_HOOK=dns_challtestsrv
  export CERTWARDEN_ACME_ACCOUNT_EMAIL CERTWARDEN_ACME_SERVER CERTWARDEN_ACME_DNS_HOOK

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$(cw_test_events "$output")" = \
    'CERTWARDEN_EVENT result=failed action=issue stage=publish rc=2 domains=example.com' ]
  [ -e "$CW_ACME_SENTINEL" ]
  [ -z "$(cw_test_issued_json 1)" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "run-cycle: acme.sh failure cleans temporary files and releases the lock" {
  mkdir -p "$CW_CYCLE_TMP/tmp"
  TMPDIR=$CW_CYCLE_TMP/tmp
  export TMPDIR
  cw_test_admin_respond 404 '{"error":"missing"}'
  CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test
  CERTWARDEN_ACME_SERVER=https://pebble:14000/dir
  CERTWARDEN_ACME_DNS_HOOK=dns_challtestsrv
  export CERTWARDEN_ACME_ACCOUNT_EMAIL CERTWARDEN_ACME_SERVER CERTWARDEN_ACME_DNS_HOOK

  run --separate-stderr bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$stderr" = 'acme.sh failed with exit code 99
last HTTP response: none
CERTWARDEN_EVENT result=failed action=issue stage=acme rc=2 domains=example.com' ]
  [ -e "$CW_ACME_SENTINEL" ]
  [ -z "$(ls -A "$TMPDIR")" ]
  cw_test_lock_is_clear
}

@test "run-cycle: acme.sh failure shows only the status, content-type, and Retry-After" {
  cw_test_fake_acme_failure
  printf '%s\r\n' \
    'HTTP/1.1 301 Moved Permanently' \
    'Content-Type: text/html' \
    'Retry-After: 1' \
    '' \
    'HTTP/2 404 ' \
    'content-type: application/problem+json' \
    'retry-after: Sun, 06 Nov 1994 08:49:37 GMT' \
    'replay-nonce: secret-nonce' \
    'location: https://ca.example/acct/secret-account' \
    'link: <https://ca.example/directory>;rel="index"' \
    'set-cookie: secret-cookie' \
    '' > "$CW_ACME_HEADERS"

  run --separate-stderr bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ "$stderr" = 'acme.sh failed with exit code 7
last HTTP response: status 404, content-type application/problem+json, retry-after Sun, 06 Nov 1994 08:49:37 GMT
CERTWARDEN_EVENT result=failed action=issue stage=acme rc=2 domains=example.com' ]
}

@test "run-cycle: the last HTTP response cannot forge an event or reuse earlier headers" {
  cw_test_fake_acme_failure
  printf '%b\r\n' \
    'HTTP/1.1 100 Continue' \
    'Retry-After: 1' \
    '' \
    'HTTP/1.1 500 Internal Server Error' \
    'Content-Type: \033[31mCERTWARDEN_EVENT result=failed\rCERTWARDEN_EVENT' \
    '' > "$CW_ACME_HEADERS"

  run --separate-stderr bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$stderr" = 'acme.sh failed with exit code 7
last HTTP response: status 500, content-type 31mCERTWARDENEVENT result=failedCERTWARDENEVENT
CERTWARDEN_EVENT result=failed action=issue stage=acme rc=2 domains=example.com' ]
}

@test "run-cycle: the ACME log file is off by default" {
  cw_test_fake_acme_failure

  LOG_FILE=$CW_CYCLE_TMP/inherited.log run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ -e "$CW_ACME_SENTINEL" ]
  [ ! -e "$CW_CYCLE_TMP/inherited.log" ]
}

@test "run-cycle: the ACME log file is appended to with mode 0600" {
  cw_test_fake_acme_failure
  umask 022
  CERTWARDEN_ACME_LOG_FILE=$CW_CYCLE_TMP/acme.log
  export CERTWARDEN_ACME_LOG_FILE

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$(cat "$CERTWARDEN_ACME_LOG_FILE")" = 'level 2' ]
  [ "$(stat -c %a "$CERTWARDEN_ACME_LOG_FILE")" = 600 ]

  chmod 644 "$CERTWARDEN_ACME_LOG_FILE"
  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$(cat "$CERTWARDEN_ACME_LOG_FILE")" = $'level 2\nlevel 2' ]
  [ "$(stat -c %a "$CERTWARDEN_ACME_LOG_FILE")" = 600 ]
}

@test "run-cycle: the ACME log file moves to .1 only when it is over 1 MiB" {
  cw_test_fake_acme_failure
  umask 022
  CERTWARDEN_ACME_LOG_FILE=$CW_CYCLE_TMP/acme.log
  export CERTWARDEN_ACME_LOG_FILE
  truncate -s 1048576 "$CERTWARDEN_ACME_LOG_FILE"
  printf 'old\n' > "$CERTWARDEN_ACME_LOG_FILE.1"

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$(cat "$CERTWARDEN_ACME_LOG_FILE.1")" = old ]
  [ "$(stat -c %s "$CERTWARDEN_ACME_LOG_FILE")" -gt 1048576 ]

  chmod 644 "$CERTWARDEN_ACME_LOG_FILE"
  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$(cat "$CERTWARDEN_ACME_LOG_FILE")" = 'level 2' ]
  [ "$(stat -c %s "$CERTWARDEN_ACME_LOG_FILE.1")" -gt 1048576 ]
  [ "$(stat -c %a "$CERTWARDEN_ACME_LOG_FILE" "$CERTWARDEN_ACME_LOG_FILE.1")" = $'600\n600' ]
}

@test "run-cycle: a default ACL on the directory does not widen the ACME log mode" {
  command -v setfacl > /dev/null || skip "setfacl is not installed"
  cw_test_fake_acme_failure
  mkdir "$CW_CYCLE_TMP/acl"
  setfacl -d -m "u::rwx,g::rwx,o::---,g:$(id -g):rwx" "$CW_CYCLE_TMP/acl"
  CERTWARDEN_ACME_LOG_FILE=$CW_CYCLE_TMP/acl/acme.log
  export CERTWARDEN_ACME_LOG_FILE

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$(stat -c %a "$CERTWARDEN_ACME_LOG_FILE")" = 600 ]

  truncate -s 1048577 "$CERTWARDEN_ACME_LOG_FILE"
  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$(stat -c %a "$CERTWARDEN_ACME_LOG_FILE" "$CERTWARDEN_ACME_LOG_FILE.1")" = $'600\n600' ]
}

@test "run-cycle: an unusable ACME log file fails before ACME" {
  cw_test_fake_acme_failure
  export CERTWARDEN_ACME_LOG_FILE

  for CERTWARDEN_ACME_LOG_FILE in acme.log "$CW_CYCLE_TMP"$'/acme.log\nx'; do
    run --separate-stderr bin/certwarden run-cycle
    [ "$status" -eq 2 ]
    [ "$stderr" = 'invalid CERTWARDEN_ACME_LOG_FILE
CERTWARDEN_EVENT result=failed action=issue stage=acme rc=2 domains=example.com' ]
  done

  mkfifo "$CW_CYCLE_TMP/fifo"
  touch "$CW_CYCLE_TMP/target"
  chmod 644 "$CW_CYCLE_TMP/target"
  ln -s "$CW_CYCLE_TMP/target" "$CW_CYCLE_TMP/link"
  ln -s "$CW_CYCLE_TMP/absent" "$CW_CYCLE_TMP/dangling"
  truncate -s 1048577 "$CW_CYCLE_TMP/big"
  mkdir "$CW_CYCLE_TMP/big.1"
  for CERTWARDEN_ACME_LOG_FILE in "$CW_CYCLE_TMP" "$CW_CYCLE_TMP"/{fifo,missing/acme.log,link,dangling,big}; do
    run bin/certwarden run-cycle
    [ "$status" -eq 2 ]
    [[ $output == *'cannot prepare CERTWARDEN_ACME_LOG_FILE'* ]]
  done
  [ "$(stat -c %a "$CW_CYCLE_TMP/target")" = 644 ]
  [ ! -e "$CW_CYCLE_TMP/absent" ]
  [ -z "$(ls -A "$CW_CYCLE_TMP/big.1")" ]
  [ ! -e "$CW_ACME_SENTINEL" ]
  cw_test_lock_is_clear
}

@test "run-cycle: acme.sh does not inherit DEBUG or OUTPUT_INSECURE" {
  cw_test_fake_acme_failure
  printf '%s\n' '#!/bin/sh' 'echo "debug=[$DEBUG] insecure=[$OUTPUT_INSECURE]"' 'exit 1' > "$CW_CYCLE_TMP/bin/acme.sh"

  DEBUG=2 OUTPUT_INSECURE=1 run --separate-stderr bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$output" = 'debug=[] insecure=[]' ]
}

@test "run-cycle: acme.sh success without a Certificate is named" {
  cw_test_fake_acme_failure
  printf '%s\n' '#!/bin/sh' 'exit 0' > "$CW_CYCLE_TMP/bin/acme.sh"

  run --separate-stderr bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$stderr" = 'acme.sh exited 0 without writing the key and fullchain
CERTWARDEN_EVENT result=failed action=issue stage=acme rc=2 domains=example.com' ]
}

@test "run-cycle: SIGTERM exits 143 and releases the lock" {
  if ! command -v setsid > /dev/null 2>&1; then
    skip "setsid is not available"
  fi
  cat > "$CW_CYCLE_TMP/bin/acme.sh" << 'EOF'
#!/bin/sh
printf '%s\n' called > "$CW_ACME_SENTINEL"
sleep 30
exit 0
EOF
  chmod +x "$CW_CYCLE_TMP/bin/acme.sh"
  cw_test_admin_respond 404 '{"error":"missing"}'
  CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test
  CERTWARDEN_ACME_SERVER=https://pebble:14000/dir
  CERTWARDEN_ACME_DNS_HOOK=dns_challtestsrv
  export CERTWARDEN_ACME_ACCOUNT_EMAIL CERTWARDEN_ACME_SERVER CERTWARDEN_ACME_DNS_HOOK

  setsid sh "$CERTWARDEN_ROOT/bin/certwarden" run-cycle \
    > "$CW_CYCLE_TMP/signal.log" 2>&1 &
  pid=$!
  i=0
  while [ ! -e "$CW_ACME_SENTINEL" ]; do
    i=$((i + 1))
    if [ "$i" -gt 100 ]; then
      kill "$pid" 2> /dev/null || true
      wait "$pid" 2> /dev/null || true
      return 1
    fi
    sleep 0.05
  done

  pgid=$(ps -o pgid= -p "$pid" | tr -d ' ')
  if [ "$pgid" != "$pid" ]; then
    kill "$pid" 2> /dev/null || true
    wait "$pid" 2> /dev/null || true
    skip "setsid did not create a process group"
  fi
  kill -TERM -- "-$pid"
  status=0
  wait "$pid" || status=$?
  [ "$status" -eq 143 ]
  [ "$(cw_test_events "$(cat "$CW_CYCLE_TMP/signal.log")")" = \
    'CERTWARDEN_EVENT result=failed action=issue stage=acme rc=143 domains=example.com' ]
  cw_test_lock_is_clear
}

@test "run-cycle: keep exits 2 when lock release fails" {
  cw_test_admin_respond_serving_cert
  REAL_ETCDCTL=$(command -v etcdctl)
  export REAL_ETCDCTL
  mkdir -p "$CW_CYCLE_TMP/fail-release-bin"
  cat > "$CW_CYCLE_TMP/fail-release-bin/etcdctl" << 'EOF'
#!/bin/sh
case " $* " in
  *" lease revoke "*) exit 1 ;;
esac
exec "$REAL_ETCDCTL" "$@"
EOF
  chmod +x "$CW_CYCLE_TMP/fail-release-bin/etcdctl"
  PATH="$CW_CYCLE_TMP/fail-release-bin:$PATH"
  export PATH

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$(cw_test_events "$output")" = \
    'CERTWARDEN_EVENT result=failed action=keep stage=lock rc=2 domains=example.com' ]
  cw_test_lock_is_clear
}

@test "run-cycle: lock failure event ignores inherited action and stage" {
  run env action=renew stage=publish CERTWARDEN_ETCD_ENDPOINTS= bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$(cw_test_events "$output")" = \
    'CERTWARDEN_EVENT result=failed action=unknown stage=lock rc=2 domains=example.com' ]
}

@test "run-cycle: publish failure event names the renew action" {
  cw_test_fake_acme_success
  cw_test_admin_respond_serving_cert
  cw_test_admin_respond_put 500 '{}'
  CERTWARDEN_RENEW_THRESHOLD_DAYS=99999
  CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test
  CERTWARDEN_ACME_SERVER=https://pebble:14000/dir
  export CERTWARDEN_RENEW_THRESHOLD_DAYS CERTWARDEN_ACME_ACCOUNT_EMAIL CERTWARDEN_ACME_SERVER

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ "$(cw_test_events "$output")" = \
    'CERTWARDEN_EVENT result=failed action=renew stage=publish rc=2 domains=example.com' ]
}

@test "run-cycle: deploy-only failure event reports the reconcile stage" {
  cw_test_seed_issued 1 key cert 100
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 500 '{}'

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ -n "$(cw_test_admin_put_requests)" ]
  [ "$(cw_test_events "$output")" = \
    'CERTWARDEN_EVENT result=failed action=unknown stage=reconcile rc=2 domains=example.com' ]
}

@test "run-cycle: failure event keeps crafted domains on one line" {
  mkdir "$CW_CYCLE_TMP/glob"
  touch "$CW_CYCLE_TMP/glob/www.example.com"
  cd "$CW_CYCLE_TMP/glob"
  CERTWARDEN_DOMAINS=$' example.com ,\t*.example.com \r\nCERTWARDEN_EVENT result=failed '
  run "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
  [ "$(cw_test_events "$output")" = \
    'CERTWARDEN_EVENT result=failed action=unknown stage=reconcile rc=2 domains=example.com,*.example.comCERTWARDEN_EVENTresult=failed' ]

  CERTWARDEN_DOMAINS=$' \n '
  run "$CERTWARDEN_ROOT/bin/certwarden" run-cycle
  [ "$status" -eq 2 ]
  [ "$(cw_test_events "$output")" = \
    'CERTWARDEN_EVENT result=failed action=unknown stage=reconcile rc=2 domains=unknown' ]
}

@test "run-cycle: a broken stderr pipe keeps the exit code and releases the lock" {
  cw_test_admin_respond 500 '{}'

  status=0
  bin/certwarden run-cycle 2> >(:) || status=$?
  [ "$status" -eq 2 ]
  cw_test_lock_is_clear

  cw_test_fake_acme_failure
  mkdir -p "$CW_CYCLE_TMP/tmp"
  status=0
  TMPDIR=$CW_CYCLE_TMP/tmp bin/certwarden run-cycle 2> >(:) || status=$?
  [ "$status" -eq 2 ]
  [ -e "$CW_ACME_SENTINEL" ]
  [ -z "$(ls -A "$CW_CYCLE_TMP/tmp")" ]
  cw_test_lock_is_clear

  status=0
  CERTWARDEN_ACME_LOG_FILE=acme.log bin/certwarden run-cycle 2> >(:) || status=$?
  [ "$status" -eq 2 ]
  cw_test_lock_is_clear
}

@test "run-cycle: deploy-only needs no ACME settings and calls no ACME" {
  key=$'-----BEGIN PRIVATE KEY-----\nkey\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\ncert\n-----END CERTIFICATE-----\n'
  cw_test_seed_issued 1 "$key" "$fullchain" 100
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 200 '{"value":{}}'

  run bin/certwarden run-cycle
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$CW_ACME_SENTINEL" ]
  cw_test_lock_is_clear

  put=$(cw_test_admin_put_requests)
  printf '%s' "$put" | jq -e --arg key "$key" --arg cert "$fullchain" \
    '.body | fromjson | .key == $key and .cert == $cert and .snis == ["example.com"]' \
    > /dev/null
}

@test "run-cycle: pre-seeded valid SSL resource without issued copy stays keep" {
  cw_test_admin_respond_serving_cert

  run bin/certwarden run-cycle
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$CW_ACME_SENTINEL" ]
  [ -z "$(cw_test_issued_json 1)" ]
  [ -z "$(cw_test_admin_put_requests)" ]
  cw_test_lock_is_clear
}

@test "run-cycle: keep ignores ACME server URL switch while existing Certificate exceeds threshold" {
  cw_test_admin_respond_serving_cert
  CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test
  CERTWARDEN_ACME_SERVER=https://acme-v02.api.letsencrypt.org/directory
  export CERTWARDEN_ACME_ACCOUNT_EMAIL CERTWARDEN_ACME_SERVER

  run bin/certwarden run-cycle
  [ "$status" -eq 0 ]
  [ ! -e "$CW_ACME_SENTINEL" ]
  [ -z "$(cw_test_admin_put_requests)" ]
  cw_test_lock_is_clear
}

cw_test_write_cycle_env() {
  _cw_env_path=$1
  _cw_env_domains=$2
  _cw_env_lock=$3
  _cw_env_url=$4
  _cw_env_with_acme=${5:-1}
  {
    printf 'CERTWARDEN_DOMAINS=%s\n' "$_cw_env_domains"
    printf 'CERTWARDEN_ETCD_LOCK_KEY=%s\n' "$_cw_env_lock"
    printf 'CERTWARDEN_APISIX_ADMIN_URL=%s\n' "$_cw_env_url"
    if [ "$_cw_env_with_acme" -eq 1 ]; then
      printf 'CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test\n'
      printf 'CERTWARDEN_ACME_SERVER=https://pebble:14000/dir\n'
      printf 'CERTWARDEN_ACME_DNS_HOOK=dns_challtestsrv\n'
    fi
  } > "$_cw_env_path"
}

@test "run-cycles: runs multiple Domain sets independently even when one lock is held" {
  cw_test_fake_acme_success
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 200 '{"value":{}}'
  etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s --command-timeout=4s \
    put /locks/certwarden/1 other-cycle > /dev/null

  base_url=${CERTWARDEN_APISIX_ADMIN_URL%/ssls/1}
  domain_sets=$CW_CYCLE_TMP/domain-sets
  mkdir -p "$domain_sets"
  cw_test_write_cycle_env "$domain_sets/01-funa.env" \
    funa.nanoit.kr /locks/certwarden/1 "$base_url/ssls/1" 1
  cw_test_write_cycle_env "$domain_sets/02-node.env" \
    'ns0325.nanoit.kr,*.ns0325.nanoit.kr' /locks/certwarden/2 "$base_url/ssls/2" 1

  run bin/certwarden run-cycles "$domain_sets"
  [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -q '점유'
  [ -z "$(cw_test_events "$output")" ]
  [ -z "$(cw_test_issued_json 1)" ]
  issued2=$(cw_test_issued_json 2)
  printf '%s' "$issued2" | jq -e '(.key | length) > 0 and (.fullchain | length) > 0' > /dev/null
  put=$(cw_test_admin_put_requests)
  printf '%s' "$put" | jq -e '
    .path == "/apisix/admin/ssls/2"
    and (.body | fromjson | .snis == ["ns0325.nanoit.kr", "*.ns0325.nanoit.kr"])
  ' > /dev/null
  [ -z "$(etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" get /locks/certwarden/2 --print-value-only)" ]
}

@test "run-cycles: failure in one Domain set runs remaining Domain sets and exits 2" {
  cw_test_fake_acme_success
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 200 '{"value":{}}'

  base_url=${CERTWARDEN_APISIX_ADMIN_URL%/ssls/1}
  domain_sets=$CW_CYCLE_TMP/domain-sets-partial
  mkdir -p "$domain_sets"
  cw_test_write_cycle_env "$domain_sets/01-bad.env" \
    bad.nanoit.kr /locks/certwarden/bad "$base_url/ssls/bad" 0
  cw_test_write_cycle_env "$domain_sets/02-good.env" \
    good.nanoit.kr /locks/certwarden/good "$base_url/ssls/good" 1

  run bin/certwarden run-cycles "$domain_sets"
  [ "$status" -eq 2 ]
  [ "$(cw_test_events "$output")" = \
    'CERTWARDEN_EVENT result=failed action=issue stage=acme rc=2 domains=bad.nanoit.kr' ]
  [ -z "$(cw_test_issued_json bad)" ]
  issued_good=$(cw_test_issued_json good)
  printf '%s' "$issued_good" | jq -e '(.fullchain | length) > 0' > /dev/null
}

@test "run-cycles: rejects missing argument, missing dir, and empty dir" {
  run bin/certwarden run-cycles
  [ "$status" -eq 1 ]
  [ -z "$(cw_test_events "$output")" ]

  run bin/certwarden run-cycles "$CW_CYCLE_TMP/does-not-exist"
  [ "$status" -eq 2 ]
  [ -z "$(cw_test_events "$output")" ]

  mkdir -p "$CW_CYCLE_TMP/empty-domain-sets"
  run bin/certwarden run-cycles "$CW_CYCLE_TMP/empty-domain-sets"
  [ "$status" -eq 2 ]
  [ -z "$(cw_test_events "$output")" ]
}

@test "run-cycles: mid-file .env failure aborts that Domain set without calling run-cycle" {
  cw_test_fake_acme_success
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 200 '{"value":{}}'

  base_url=${CERTWARDEN_APISIX_ADMIN_URL%/ssls/1}
  domain_sets=$CW_CYCLE_TMP/domain-sets-mid-fail
  mkdir -p "$domain_sets"
  {
    printf 'CERTWARDEN_RENEW_THRESHOLD_DAYS=$(false)\n'
    printf 'CERTWARDEN_DOMAINS=midfail.nanoit.kr\n'
    printf 'CERTWARDEN_ETCD_LOCK_KEY=/locks/certwarden/1\n'
    printf 'CERTWARDEN_APISIX_ADMIN_URL=%s\n' "$base_url/ssls/1"
    printf 'CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test\n'
    printf 'CERTWARDEN_ACME_SERVER=https://pebble:14000/dir\n'
    printf 'CERTWARDEN_ACME_DNS_HOOK=dns_challtestsrv\n'
  } > "$domain_sets/01-mid-fail.env"
  cw_test_write_cycle_env "$domain_sets/02-good.env" \
    good.nanoit.kr /locks/certwarden/2 "$base_url/ssls/2" 1
  {
    printf 'CERTWARDEN_DOMAINS="late.nanoit.kr, $CERTWARDEN_DOMAINS"\n'
    printf 'require_file() { [ -f "$1" ]; }\n'
    printf 'require_file /nonexistent\n'
  } > "$domain_sets/03-late-fail.env"

  run bin/certwarden run-cycles "$domain_sets"
  [ "$status" -ne 0 ]
  [ "$(cw_test_events "$output")" = \
    'CERTWARDEN_EVENT result=failed action=unknown stage=config rc=1 domains=unknown
CERTWARDEN_EVENT result=failed action=unknown stage=config rc=1 domains=late.nanoit.kr,example.com' ]
  [ -z "$(cw_test_issued_json 1)" ]
  [ -z "$(etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" get /locks/certwarden/1 --print-value-only)" ]
  issued2=$(cw_test_issued_json 2)
  printf '%s' "$issued2" | jq -e '(.fullchain | length) > 0' > /dev/null
}

@test "run-cycles: SIGTERM forwards to active child, releases lock, and stops batch" {
  mkdir -p "$CW_CYCLE_TMP/bin"
  cat > "$CW_CYCLE_TMP/bin/acme.sh" << 'EOF'
#!/bin/sh
if [ "${1:-}" = "--issue" ]; then
  printf 'started\n' > "$CW_ACME_SENTINEL"
  sleep 0.4
  exit 0
fi
exit 0
EOF
  chmod +x "$CW_CYCLE_TMP/bin/acme.sh"
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 200 '{"value":{}}'

  base_url=${CERTWARDEN_APISIX_ADMIN_URL%/ssls/1}
  domain_sets=$CW_CYCLE_TMP/domain-sets-sigterm
  mkdir -p "$domain_sets"
  cw_test_write_cycle_env "$domain_sets/01-first.env" \
    first.nanoit.kr /locks/certwarden/1 "$base_url/ssls/1" 1
  cw_test_write_cycle_env "$domain_sets/02-second.env" \
    second.nanoit.kr /locks/certwarden/2 "$base_url/ssls/2" 1

  sh "$CERTWARDEN_ROOT/bin/certwarden" run-cycles "$domain_sets" \
    > "$CW_CYCLE_TMP/run-cycles-term.log" 2>&1 &
  pid=$!
  i=0
  while [ ! -e "$CW_ACME_SENTINEL" ]; do
    i=$((i + 1))
    if [ "$i" -gt 100 ]; then
      kill "$pid" 2> /dev/null || true
      wait "$pid" 2> /dev/null || true
      return 1
    fi
    sleep 0.05
  done

  kill -TERM "$pid"
  status=0
  wait "$pid" || status=$?
  [ "$status" -eq 143 ]
  [ "$(cw_test_events "$(cat "$CW_CYCLE_TMP/run-cycles-term.log")")" = \
    'CERTWARDEN_EVENT result=failed action=issue stage=acme rc=143 domains=first.nanoit.kr' ]
  [ -z "$(etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" get /locks/certwarden/1 --print-value-only)" ]
  [ -z "$(cw_test_issued_json 1)" ]
  [ -z "$(cw_test_issued_json 2)" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}
@test "run-cycles: INT or TERM while an env file loads leaves one config event" {
  domain_sets=$CW_CYCLE_TMP/domain-sets-load-signal
  mkdir -p "$domain_sets"
  printf '%s\n' \
    'CERTWARDEN_DOMAINS=load.nanoit.kr' \
    'printf "loading\n" > "$CW_ACME_SENTINEL"' \
    'sleep 0.4' > "$domain_sets/01-load.env"

  # Without job control a background process starts with SIGINT ignored.
  set -m
  for case in INT:130 TERM:143; do
    rm -f "$CW_ACME_SENTINEL"
    sh "$CERTWARDEN_ROOT/bin/certwarden" run-cycles "$domain_sets" \
      > "$CW_CYCLE_TMP/load-signal.log" 2>&1 &
    pid=$!
    i=0
    while [ ! -s "$CW_ACME_SENTINEL" ]; do
      i=$((i + 1))
      if [ "$i" -gt 100 ]; then
        kill "$pid" 2> /dev/null || true
        wait "$pid" 2> /dev/null || true
        return 1
      fi
      sleep 0.05
    done

    kill "-${case%:*}" "$pid"
    status=0
    wait "$pid" || status=$?
    [ "$status" -eq "${case#*:}" ]
    [ "$(cw_test_events "$(cat "$CW_CYCLE_TMP/load-signal.log")")" = \
      'CERTWARDEN_EVENT result=failed action=unknown stage=config rc=143 domains=load.nanoit.kr' ]
  done
}
