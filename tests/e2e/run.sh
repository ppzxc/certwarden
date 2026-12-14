#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
cd "$root/tests/e2e"

CW_E2E_PROJECT="certwarden-e2e-$$"
CW_E2E_TMP=$(mktemp -d)
export CW_E2E_PROJECT CW_E2E_TMP

cw_compose() {
  docker compose -p "$CW_E2E_PROJECT" -f "$root/tests/e2e/compose.yml" "$@"
}

cw_fail() {
  printf 'e2e: %s\n' "$*" >&2
  exit 1
}

cw_cleanup() {
  _cw_cleanup_status=$?
  trap - EXIT INT TERM
  if [ "$_cw_cleanup_status" -ne 0 ]; then
    cw_compose logs --no-color || true
  fi
  cw_compose down -v --remove-orphans > /dev/null 2>&1 || true
  rm -rf "$CW_E2E_TMP"
  exit "$_cw_cleanup_status"
}
trap cw_cleanup EXIT INT TERM

cw_wait_for() {
  _cw_wait_name=$1
  shift
  _cw_wait_i=0
  while :; do
    if "$@"; then
      return 0
    fi
    _cw_wait_i=$((_cw_wait_i + 1))
    if [ "$_cw_wait_i" -gt 120 ]; then
      cw_fail "$_cw_wait_name did not become ready"
    fi
    sleep 1
  done
}

cw_check_pebble() {
  curl --silent --fail --cacert "$root/tests/e2e/pebble.minica.pem" \
    https://127.0.0.1:24000/dir > /dev/null 2>&1
}

cw_check_challtestsrv() {
  curl --silent --output /dev/null \
    http://127.0.0.1:28055/ > /dev/null 2>&1
}

cw_check_etcd() {
  curl --silent --fail http://127.0.0.1:22379/health > /dev/null 2>&1
}

cw_check_apisix() {
  _cw_apisix_code=$(curl --silent --output /dev/null --write-out '%{http_code}' \
    --header 'X-API-KEY: e2e-admin-key' \
    http://127.0.0.1:29180/apisix/admin/ssls/1 2> /dev/null || true)
  [ "$_cw_apisix_code" = 200 ] || [ "$_cw_apisix_code" = 404 ]
}

cw_etcdctl() {
  cw_compose exec -T etcd etcdctl --endpoints=http://127.0.0.1:2379 "$@"
}

cw_run_cycle() {
  _cw_cycle_log=$1
  shift
  _cw_cycle_rc=0
  cw_compose run --rm --no-deps -T "$@" certwarden run-cycle \
    > "$_cw_cycle_log" 2>&1 || _cw_cycle_rc=$?
  cat "$_cw_cycle_log"
  return "$_cw_cycle_rc"
}

cw_fetch_cert() {
  _cw_fetch_sni=$1
  _cw_fetch_out=$2
  timeout 10s openssl s_client \
    -connect 127.0.0.1:29443 \
    -servername "$_cw_fetch_sni" \
    < /dev/null 2> /dev/null |
    openssl x509 -outform PEM > "$_cw_fetch_out" 2> /dev/null
}

cw_wait_cert() {
  _cw_wait_cert_sni=$1
  _cw_wait_cert_out=$2
  _cw_wait_cert_i=0
  while :; do
    if cw_fetch_cert "$_cw_wait_cert_sni" "$_cw_wait_cert_out" &&
      [ -s "$_cw_wait_cert_out" ] &&
      openssl x509 -in "$_cw_wait_cert_out" -noout \
        -checkhost "$_cw_wait_cert_sni" > /dev/null 2>&1; then
      return 0
    fi
    _cw_wait_cert_i=$((_cw_wait_cert_i + 1))
    if [ "$_cw_wait_cert_i" -gt 60 ]; then
      cw_fail "no serving Certificate for $_cw_wait_cert_sni"
    fi
    sleep 1
  done
}

cw_fingerprint() {
  openssl x509 -in "$1" -noout -fingerprint -sha256 | sed 's/^.*=//'
}

cw_assert_domains() {
  _cw_assert_cert=$1
  shift
  for _cw_assert_domain in "$@"; do
    openssl x509 -in "$_cw_assert_cert" -noout \
      -checkhost "$_cw_assert_domain" > /dev/null 2>&1 ||
      cw_fail "Certificate does not cover $_cw_assert_domain"
  done
}

cw_assert_p384() {
  openssl x509 -in "$1" -noout -text 2> /dev/null |
    grep -q 'ASN1 OID: secp384r1' ||
    cw_fail "Certificate key is not ECDSA P-384"
}

cw_assert_short_lived() {
  if openssl x509 -in "$1" -checkend 3900 > /dev/null 2>&1; then
    cw_fail "Certificate is not within the expected one-hour lifetime"
  fi
}

cw_assert_issued_copy() {
  _cw_assert_issued_id=$1
  _cw_assert_issued_json=$(cw_etcdctl get \
    "/certwarden/issued/$_cw_assert_issued_id" --print-value-only)
  [ -n "$_cw_assert_issued_json" ] ||
    cw_fail "issued copy $_cw_assert_issued_id is missing"
  printf '%s' "$_cw_assert_issued_json" | jq -e '
    (.key | length) > 0
    and (.fullchain | length) > 0
    and (.recorded_at | type) == "number"
    and ((.recorded_at | floor) == .recorded_at)
  ' > /dev/null || cw_fail "issued copy $_cw_assert_issued_id is invalid"
  cw_etcdctl get "/certwarden/issued/$_cw_assert_issued_id" \
    --write-out=json | jq -e '
      (.kvs | length) == 1 and ((.kvs[0].lease // 0) == 0)
    ' > /dev/null || cw_fail "issued copy $_cw_assert_issued_id has a lease"
}

cw_assert_lock_clear() {
  [ -z "$(cw_etcdctl get /locks/certwarden --print-value-only)" ] ||
    cw_fail "Cycle lock was not released"
}

cw_assert_no_cloudflare() {
  if grep -q 'dns_cf' "$1"; then
    cw_fail "Cloudflare DNS hook was invoked"
  fi
}

cw_compose build certwarden
cw_compose up -d etcd pebble challtestsrv

cw_wait_for etcd cw_check_etcd
cw_wait_for challtestsrv cw_check_challtestsrv
cw_wait_for Pebble cw_check_pebble

# APISIX gives up after its startup etcd retries, so start it only after
# the etcd endpoint is answering.
cw_compose up -d apisix
cw_wait_for APISIX cw_check_apisix

cw_run_cycle "$CW_E2E_TMP/cycle-1.log"
cw_assert_no_cloudflare "$CW_E2E_TMP/cycle-1.log"
cw_wait_cert alpha.certwarden.test "$CW_E2E_TMP/first.pem"
cw_assert_domains "$CW_E2E_TMP/first.pem" \
  alpha.certwarden.test beta.certwarden.test
cw_assert_p384 "$CW_E2E_TMP/first.pem"
cw_assert_short_lived "$CW_E2E_TMP/first.pem"
cw_assert_issued_copy 1
cw_assert_lock_clear
first_fingerprint=$(cw_fingerprint "$CW_E2E_TMP/first.pem")

cw_run_cycle "$CW_E2E_TMP/cycle-2.log"
cw_assert_no_cloudflare "$CW_E2E_TMP/cycle-2.log"
_cw_renew_i=0
while :; do
  if cw_fetch_cert alpha.certwarden.test "$CW_E2E_TMP/second.pem" &&
    [ -s "$CW_E2E_TMP/second.pem" ] &&
    second_fingerprint=$(cw_fingerprint "$CW_E2E_TMP/second.pem") &&
    [ "$second_fingerprint" != "$first_fingerprint" ]; then
    break
  fi
  _cw_renew_i=$((_cw_renew_i + 1))
  if [ "$_cw_renew_i" -gt 60 ]; then
    cw_fail "second Cycle did not replace the serving Certificate"
  fi
  sleep 1
done
cw_assert_domains "$CW_E2E_TMP/second.pem" \
  alpha.certwarden.test beta.certwarden.test
cw_assert_p384 "$CW_E2E_TMP/second.pem"
cw_assert_short_lived "$CW_E2E_TMP/second.pem"
cw_assert_lock_clear

# ADR 0004: ACME can succeed while the SSL resource PUT fails. The next
# Cycle must recover from the issued copy after the CA is unreachable.
recovery_issue_rc=0
cw_run_cycle "$CW_E2E_TMP/recovery-issue.log" \
  -e APISIX_ADMIN_URL=http://apisix:9180/apisix/admin/ssls/2 \
  -e APISIX_ADMIN_KEY=e2e-viewer-key \
  -e DOMAINS=recovery.certwarden.test || recovery_issue_rc=$?
[ "$recovery_issue_rc" -ne 0 ] ||
  cw_fail "viewer Admin key unexpectedly deployed the SSL resource"
cw_assert_issued_copy 2
cw_assert_lock_clear

cw_compose stop pebble challtestsrv
cw_run_cycle "$CW_E2E_TMP/recovery-deploy.log" \
  -e APISIX_ADMIN_URL=http://apisix:9180/apisix/admin/ssls/2 \
  -e APISIX_ADMIN_KEY=e2e-admin-key \
  -e DOMAINS=recovery.certwarden.test
cw_wait_cert recovery.certwarden.test "$CW_E2E_TMP/recovery.pem"
cw_assert_domains "$CW_E2E_TMP/recovery.pem" recovery.certwarden.test
cw_assert_lock_clear

printf '%s\n' 'e2e ok'
