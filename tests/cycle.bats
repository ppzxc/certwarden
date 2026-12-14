#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  unset ETCD_LOCK_KEY
  unset ACME_ACCOUNT_EMAIL ACME_SERVER ACME_DNS_HOOK ACME_DNS_SLEEP CA_BUNDLE
  unset ACCOUNT_EMAIL CERTWARDEN_WRITE_GUARD
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/lock_etcd.sh"
  cw_test_etcd_start 23794 23894
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/deploy_admin.sh"
  cw_test_admin_start
  DOMAINS=example.com
  RENEW_THRESHOLD_DAYS=30
  APISIX_SNIS=
  export DOMAINS RENEW_THRESHOLD_DAYS APISIX_SNIS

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
  ACME_SERVER=https://pebble:14000/dir
  export ACME_SERVER

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ ! -e "$CW_ACME_SENTINEL" ]
  [ -z "$(cw_test_admin_put_requests)" ]
  cw_test_lock_is_clear
}

@test "run-cycle: issue fails before ACME when the server is missing" {
  cw_test_admin_respond 404 '{"error":"missing"}'
  ACME_ACCOUNT_EMAIL=certwarden@example.test
  export ACME_ACCOUNT_EMAIL

  run bin/certwarden run-cycle
  [ "$status" -eq 2 ]
  [ ! -e "$CW_ACME_SENTINEL" ]
  [ -z "$(cw_test_admin_put_requests)" ]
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