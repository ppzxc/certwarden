#!/bin/sh
# Single-Node E2E harness stages and evidence helpers.
# Sourced by run.sh. This file only defines functions and defaults.

CW_E2E_ROOT=${CW_E2E_ROOT:-$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)}
CW_E2E_DIR=${CW_E2E_DIR:-$CW_E2E_ROOT/tests/e2e}
CW_E2E_EVIDENCE_ROOT=${CW_E2E_EVIDENCE_ROOT:-$CW_E2E_ROOT/.e2e-evidence}
CW_E2E_STATE_DIR=${CW_E2E_STATE_DIR:-$CW_E2E_EVIDENCE_ROOT/state}
CW_E2E_COMPOSE_FILE=${CW_E2E_COMPOSE_FILE:-$CW_E2E_DIR/compose.yml}

cw_e2e_defaults() {
  CW_E2E_PEBBLE_PORT=${CW_E2E_PEBBLE_PORT:-24000}
  CW_E2E_PEBBLE_MGMT_PORT=${CW_E2E_PEBBLE_MGMT_PORT:-25000}
  CW_E2E_CHALLTESTSRV_DNS_PORT=${CW_E2E_CHALLTESTSRV_DNS_PORT:-28053}
  CW_E2E_CHALLTESTSRV_HTTP_PORT=${CW_E2E_CHALLTESTSRV_HTTP_PORT:-28055}
  CW_E2E_ETCD_PORT=${CW_E2E_ETCD_PORT:-22379}
  CW_E2E_APISIX_ADMIN_PORT=${CW_E2E_APISIX_ADMIN_PORT:-29180}
  CW_E2E_APISIX_SSL_PORT=${CW_E2E_APISIX_SSL_PORT:-29443}
  CW_E2E_ADMIN_KEY=${CW_E2E_ADMIN_KEY:-e2e-admin-key}
  CW_E2E_VIEWER_KEY=${CW_E2E_VIEWER_KEY:-e2e-viewer-key}
  export CW_E2E_PEBBLE_PORT CW_E2E_PEBBLE_MGMT_PORT
  export CW_E2E_CHALLTESTSRV_DNS_PORT CW_E2E_CHALLTESTSRV_HTTP_PORT
  export CW_E2E_ETCD_PORT CW_E2E_APISIX_ADMIN_PORT CW_E2E_APISIX_SSL_PORT
}

cw_e2e_defaults

cw_log() {
  printf 'e2e: %s\n' "$*" >&2
}

cw_fail() {
  printf 'e2e: %s\n' "$*" >&2
  return 1
}

cw_compose() {
  docker compose -p "$CW_E2E_PROJECT" -f "$CW_E2E_COMPOSE_FILE" "$@"
}

cw_sh_quote() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

cw_state_index_write() {
  mkdir -p "$CW_E2E_STATE_DIR"
  {
    printf 'run_id=%s\n' "$CW_E2E_RUN_ID"
    printf 'project=%s\n' "$CW_E2E_PROJECT"
    printf 'evidence_dir=%s\n' "$CW_E2E_RUN_DIR"
    printf 'owned=%s\n' "${CW_E2E_OWNED:-0}"
    printf 'started=%s\n' "${CW_E2E_STARTED:-0}"
  } > "$CW_E2E_STATE_DIR/current.tmp"
  mv "$CW_E2E_STATE_DIR/current.tmp" "$CW_E2E_STATE_DIR/current"
}

cw_state_index_clear() {
  rm -f "$CW_E2E_STATE_DIR/current"
}

cw_env_snapshot() {
  # bash prints `declare -x`; POSIX sh prints `export`. Normalize so the
  # snapshot can be sourced from a function without creating locals.
  export -p | sed 's/^declare -x /export /' > "$1"
}

cw_env_restore() {
  _cw_env_restore_file=$1
  for _cw_env_restore_name in $(env |
    sed -n 's/^\(CW_E2E_[A-Za-z0-9_]*\)=.*/\1/p'); do
    unset "$_cw_env_restore_name"
  done
  # shellcheck disable=SC1090
  . "$_cw_env_restore_file"
}

cw_run_path() {
  if [ -n "${CW_E2E_RUN_DIR:-}" ]; then
    printf '%s\n' "$CW_E2E_RUN_DIR"
    return 0
  fi
  if [ -n "${CW_E2E_RUN_ID:-}" ]; then
    printf '%s\n' "$CW_E2E_EVIDENCE_ROOT/$CW_E2E_RUN_ID"
    return 0
  fi
  if [ -f "$CW_E2E_STATE_DIR/current" ]; then
    _cw_indexed_dir=$(sed -n 's/^evidence_dir=//p' \
      "$CW_E2E_STATE_DIR/current" | tail -n 1)
    if [ -n "${_cw_indexed_dir:-}" ]; then
      printf '%s\n' "$_cw_indexed_dir"
      return 0
    fi
  fi
  _cw_run_pointer=${CW_E2E_RUN_POINTER:-$CW_E2E_EVIDENCE_ROOT/current}
  if [ -f "$_cw_run_pointer" ]; then
    IFS= read -r _cw_current < "$_cw_run_pointer" || true
    if [ -n "${_cw_current:-}" ]; then
      printf '%s\n' "$_cw_current"
      return 0
    fi
  fi
  return 1
}

cw_state_write() {
  mkdir -p "$CW_E2E_RUN_DIR/state"
  {
    printf 'CW_E2E_RUN_ID=%s\n' "$(cw_sh_quote "$CW_E2E_RUN_ID")"
    printf 'CW_E2E_PROJECT=%s\n' "$(cw_sh_quote "$CW_E2E_PROJECT")"
    printf 'CW_E2E_OWNED=%s\n' "$(cw_sh_quote "${CW_E2E_OWNED:-0}")"
    printf 'CW_E2E_STARTED=%s\n' "$(cw_sh_quote "${CW_E2E_STARTED:-0}")"
    printf 'CW_E2E_TMP=%s\n' "$(cw_sh_quote "${CW_E2E_TMP:-}")"
    printf 'CW_E2E_CREATED_AT=%s\n' "$(cw_sh_quote "${CW_E2E_CREATED_AT:-}")"
    printf 'CW_E2E_PEBBLE_PORT=%s\n' "$(cw_sh_quote "$CW_E2E_PEBBLE_PORT")"
    printf 'CW_E2E_PEBBLE_MGMT_PORT=%s\n' \
      "$(cw_sh_quote "$CW_E2E_PEBBLE_MGMT_PORT")"
    printf 'CW_E2E_CHALLTESTSRV_DNS_PORT=%s\n' \
      "$(cw_sh_quote "$CW_E2E_CHALLTESTSRV_DNS_PORT")"
    printf 'CW_E2E_CHALLTESTSRV_HTTP_PORT=%s\n' \
      "$(cw_sh_quote "$CW_E2E_CHALLTESTSRV_HTTP_PORT")"
    printf 'CW_E2E_ETCD_PORT=%s\n' "$(cw_sh_quote "$CW_E2E_ETCD_PORT")"
    printf 'CW_E2E_APISIX_ADMIN_PORT=%s\n' \
      "$(cw_sh_quote "$CW_E2E_APISIX_ADMIN_PORT")"
    printf 'CW_E2E_APISIX_SSL_PORT=%s\n' \
      "$(cw_sh_quote "$CW_E2E_APISIX_SSL_PORT")"
    printf 'CW_E2E_RUN_PREFIX=%s\n' "$(cw_sh_quote "${CW_E2E_RUN_PREFIX:-}")"
    printf 'CW_E2E_TOPOLOGY=%s\n' \
      "$(cw_sh_quote "${CW_E2E_TOPOLOGY:-single-node-bridge}")"
    printf 'CW_E2E_SIMULATION=%s\n' \
      "$(cw_sh_quote "${CW_E2E_SIMULATION:-true}")"
    if command -v cw_state_write_extra > /dev/null 2>&1; then
      cw_state_write_extra
    fi
  } > "$CW_E2E_RUN_DIR/state/env.tmp"
  mv "$CW_E2E_RUN_DIR/state/env.tmp" "$CW_E2E_RUN_DIR/state/env"
  if [ -n "${CW_E2E_RUN_ID:-}" ] && [ -n "${CW_E2E_PROJECT:-}" ]; then
    cw_state_index_write
  fi
}

cw_state_load() {
  _cw_state_file=$1/state/env
  [ -f "$_cw_state_file" ] || return 1
  # shellcheck disable=SC1090
  . "$_cw_state_file"
  cw_e2e_defaults
  export CW_E2E_RUN_ID CW_E2E_PROJECT CW_E2E_OWNED CW_E2E_STARTED CW_E2E_TMP
  export CW_E2E_RUN_PREFIX CW_E2E_TOPOLOGY CW_E2E_SIMULATION
  if command -v cw_state_load_extra > /dev/null 2>&1; then
    cw_state_load_extra
  fi
  return 0
}

cw_run_new() {
  cw_e2e_defaults
  CW_E2E_RUN_ID=${CW_E2E_RUN_ID:-${CW_E2E_RUN_PREFIX:-}$(date -u +%Y%m%dt%H%M%Sz)-$$}
  CW_E2E_RUN_DIR=${CW_E2E_RUN_DIR:-$CW_E2E_EVIDENCE_ROOT/$CW_E2E_RUN_ID}
  CW_E2E_PROJECT=${CW_E2E_PROJECT:-certwarden-e2e-$CW_E2E_RUN_ID}
  CW_E2E_PROJECT=$(printf '%s' "$CW_E2E_PROJECT" |
    tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/-/g')
  case $CW_E2E_PROJECT in
    certwarden-e2e-?*) ;;
    *)
      cw_fail "Compose project must start with certwarden-e2e-"
      return 1
      ;;
  esac
  CW_E2E_CREATED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  CW_E2E_OWNED=${CW_E2E_OWNED:-0}
  CW_E2E_STARTED=${CW_E2E_STARTED:-0}
  if [ -z "${CW_E2E_TMP:-}" ]; then
    CW_E2E_TMP=$(mktemp -d "${TMPDIR:-/tmp}/certwarden-e2e-$CW_E2E_RUN_ID.XXXXXX")
  fi
  export CW_E2E_RUN_ID CW_E2E_RUN_DIR CW_E2E_PROJECT CW_E2E_CREATED_AT
  export CW_E2E_OWNED CW_E2E_STARTED CW_E2E_TMP
  mkdir -p "$CW_E2E_RUN_DIR/state" "$CW_E2E_RUN_DIR/cycles" \
    "$CW_E2E_RUN_DIR/certificates" "$CW_E2E_RUN_DIR/issued" \
    "$CW_E2E_RUN_DIR/locks" "$CW_E2E_RUN_DIR/doctor" \
    "$CW_E2E_RUN_DIR/apisix" "$CW_E2E_RUN_DIR/etcd" \
    "$CW_E2E_RUN_DIR/logs" "$CW_E2E_RUN_DIR/down" \
    "$CW_E2E_RUN_DIR/up" "$CW_E2E_RUN_DIR/persistence"
  mkdir -p "$CW_E2E_EVIDENCE_ROOT"
  _cw_run_pointer=${CW_E2E_RUN_POINTER:-$CW_E2E_EVIDENCE_ROOT/current}
  printf '%s\n' "$CW_E2E_RUN_DIR" > "$_cw_run_pointer.tmp"
  mv "$_cw_run_pointer.tmp" "$_cw_run_pointer"
  cw_state_write
  cw_state_index_write
}

cw_run_open() {
  _cw_open_dir=$(cw_run_path) || return 1
  [ -d "$_cw_open_dir" ] || return 1
  CW_E2E_RUN_DIR=$_cw_open_dir
  export CW_E2E_RUN_DIR
  cw_state_load "$_cw_open_dir"
}

cw_project_containers() {
  docker ps -a \
    --filter "label=com.docker.compose.project=$CW_E2E_PROJECT" \
    --format '{{.ID}} {{.Names}} {{.State}}' 2> /dev/null || true
}

cw_port_owner() {
  _cw_port=$1
  _cw_proto=$2
  _cw_owner=$(docker ps --filter "publish=$_cw_port" \
    --format '{{.Label "com.docker.compose.project"}} {{.Names}}' \
    2> /dev/null | sed '/^$/d' | head -n 1 || true)
  if [ -n "$_cw_owner" ]; then
    printf '%s\n' "$_cw_owner"
    return 0
  fi
  if command -v ss > /dev/null 2>&1; then
    if [ "$_cw_proto" = udp ]; then
      _cw_ss=$(ss -uln "sport = :$_cw_port" 2> /dev/null || true)
    else
      _cw_ss=$(ss -ltn "sport = :$_cw_port" 2> /dev/null || true)
    fi
    if [ "$(printf '%s\n' "$_cw_ss" | sed '/^$/d' | wc -l)" -gt 1 ]; then
      printf 'host process\n'
      return 0
    fi
  fi
  return 1
}

cw_admin_url() {
  printf 'http://127.0.0.1:%s%s\n' "$CW_E2E_APISIX_ADMIN_PORT" "$1"
}

cw_admin_status() {
  _cw_admin_key=$1
  _cw_admin_path=$2
  _cw_admin_rc=0
  _cw_admin_response=$(curl --silent --show-error \
    --write-out '\n%{http_code}' \
    --header "X-API-KEY: $_cw_admin_key" \
    "$(cw_admin_url "$_cw_admin_path")" 2> /dev/null) || _cw_admin_rc=$?
  if [ "$_cw_admin_rc" -ne 0 ]; then
    printf '000\n'
    return 0
  fi
  printf '%s\n' "${_cw_admin_response##*
}"
}

cw_admin_request() {
  _cw_admin_key=$1
  _cw_admin_path=$2
  _cw_admin_response=$(curl --silent --show-error \
    --write-out '\n%{http_code}' \
    --header "X-API-KEY: $_cw_admin_key" \
    "$(cw_admin_url "$_cw_admin_path")") || return 1
  _cw_admin_code=${_cw_admin_response##*
}
  _cw_admin_body=${_cw_admin_response%
*}
  [ "$_cw_admin_code" = 200 ] || return 1
  printf '%s' "$_cw_admin_body"
}

cw_check_pebble() {
  curl --silent --fail --cacert "$CW_E2E_DIR/pebble.minica.pem" \
    "https://127.0.0.1:$CW_E2E_PEBBLE_PORT/dir" > /dev/null 2>&1
}

cw_check_challtestsrv() {
  curl --silent --output /dev/null \
    "http://127.0.0.1:$CW_E2E_CHALLTESTSRV_HTTP_PORT/" > /dev/null 2>&1
}

cw_check_etcd() {
  curl --silent --fail \
    "http://127.0.0.1:$CW_E2E_ETCD_PORT/health" > /dev/null 2>&1
}

cw_check_apisix() {
  _cw_apisix_code=$(cw_admin_status "$CW_E2E_ADMIN_KEY" /apisix/admin/ssls/1)
  [ "$_cw_apisix_code" = 200 ] || [ "$_cw_apisix_code" = 404 ]
}

cw_etcdctl() {
  cw_compose exec -T etcd etcdctl --endpoints=http://127.0.0.1:2379 "$@"
}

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
      return 1
    fi
    sleep 1
  done
}

cw_fetch_cert() {
  _cw_fetch_sni=$1
  _cw_fetch_out=$2
  timeout 10s openssl s_client \
    -connect "127.0.0.1:$CW_E2E_APISIX_SSL_PORT" \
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
      return 1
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
      -checkhost "$_cw_assert_domain" > /dev/null 2>&1 || {
        cw_fail "Certificate does not cover $_cw_assert_domain"
        return 1
      }
  done
}

cw_assert_p384() {
  openssl x509 -in "$1" -noout -text 2> /dev/null |
    grep -q 'ASN1 OID: secp384r1' || {
      cw_fail "Certificate key is not ECDSA P-384"
      return 1
    }
}

cw_assert_short_lived() {
  if openssl x509 -in "$1" -checkend 3900 > /dev/null 2>&1; then
    cw_fail "Certificate is not within the expected one-hour lifetime"
    return 1
  fi
}

cw_assert_issued_copy() {
  _cw_assert_issued_id=$1
  _cw_assert_issued_json=$(cw_etcdctl get \
    "/certwarden/issued/$_cw_assert_issued_id" --print-value-only) || {
      cw_fail "issued copy $_cw_assert_issued_id is missing"
      return 1
    }
  [ -n "$_cw_assert_issued_json" ] || {
    cw_fail "issued copy $_cw_assert_issued_id is missing"
    return 1
  }
  printf '%s' "$_cw_assert_issued_json" | jq -e '
    (.key | length) > 0
    and (.fullchain | length) > 0
    and (.recorded_at | type) == "number"
    and ((.recorded_at | floor) == .recorded_at)
  ' > /dev/null || {
    cw_fail "issued copy $_cw_assert_issued_id is invalid"
    return 1
  }
  cw_etcdctl get "/certwarden/issued/$_cw_assert_issued_id" \
    --write-out=json | jq -e '
      (.kvs | length) == 1 and ((.kvs[0].lease // 0) == 0)
    ' > /dev/null || {
      cw_fail "issued copy $_cw_assert_issued_id has a lease"
      return 1
    }
}

cw_assert_lock_clear() {
  [ -z "$(cw_etcdctl get /locks/certwarden --print-value-only)" ] || {
    cw_fail "Cycle lock was not released"
    return 1
  }
}

cw_assert_no_cloudflare() {
  if grep -q 'dns_cf' "$1"; then
    cw_fail "Cloudflare DNS hook was invoked"
    return 1
  fi
}

cw_sanitize_stream() {
  awk '
    /-----BEGIN [A-Z ]*PRIVATE KEY-----/ {
      in_key = 1
      print "[redacted private key]"
      next
    }
    in_key {
      if (/-----END [A-Z ]*PRIVATE KEY-----/) {
        in_key = 0
      }
      next
    }
    { print }
  '
}

cw_run_cycle() {
  _cw_cycle_name=$1
  shift
  _cw_cycle_tmp=$CW_E2E_TMP/cycle-$_cw_cycle_name.log
  _cw_cycle_log=$CW_E2E_RUN_DIR/cycles/$_cw_cycle_name.log
  _cw_cycle_rc=0
  mkdir -p "$CW_E2E_RUN_DIR/cycles" "$CW_E2E_TMP"
  cw_compose run --rm --no-deps -T "$@" \
    "${CW_E2E_CERTWARDEN_SERVICE:-certwarden}" run-cycle \
    > "$_cw_cycle_tmp" 2>&1 || _cw_cycle_rc=$?
  cw_sanitize_stream < "$_cw_cycle_tmp" > "$_cw_cycle_log"
  printf '%s\n' "$_cw_cycle_rc" > "$CW_E2E_RUN_DIR/cycles/$_cw_cycle_name.rc"
  printf '%s\n' "$_cw_cycle_rc" > "$CW_E2E_RUN_DIR/cycles/$_cw_cycle_name.exit"
  cat "$_cw_cycle_log"
  rm -f "$_cw_cycle_tmp"
  return "$_cw_cycle_rc"
}

# A keep Cycle must not need ACME or write access. Blank ACME settings make an
# accidental issue/renew fail instead of silently reaching the CA, and the
# read-only Admin key makes an accidental SSL write fail.
cw_run_cycle_keep() {
  _cw_keep_name=$1
  shift
  cw_run_cycle "$_cw_keep_name" \
    -e RENEW_THRESHOLD_DAYS=0 \
    -e ACME_ACCOUNT_EMAIL= \
    -e ACME_SERVER= \
    -e APISIX_ADMIN_KEY=e2e-viewer-key \
    "$@"
}

cw_assert_no_acme_log() {
  _cw_no_acme_log=$1
  if grep -Eq 'dns_cf|dns_challtestsrv|acme\.sh|ACME_ACCOUNT_EMAIL|ACME_SERVER' \
    "$_cw_no_acme_log" 2> /dev/null; then
    cw_fail "ACME was invoked during a keep Cycle"
    return 1
  fi
}

cw_record_cert() {
  _cw_cert_name=$1
  _cw_cert_pem=$2
  [ -s "$_cw_cert_pem" ] || return 1
  mkdir -p "$CW_E2E_RUN_DIR/certificates"
  cp "$_cw_cert_pem" "$CW_E2E_RUN_DIR/certificates/$_cw_cert_name.pem"
  _cw_cert_fp=$(cw_fingerprint "$_cw_cert_pem") || return 1
  printf '%s\n' "$_cw_cert_fp" \
    > "$CW_E2E_RUN_DIR/certificates/$_cw_cert_name.sha256"
  _cw_cert_subject=$(openssl x509 -in "$_cw_cert_pem" -noout \
    -subject -nameopt RFC2253 2> /dev/null | sed 's/^subject=//' || true)
  _cw_cert_issuer=$(openssl x509 -in "$_cw_cert_pem" -noout \
    -issuer -nameopt RFC2253 2> /dev/null | sed 's/^issuer=//' || true)
  _cw_cert_not_after=$(openssl x509 -in "$_cw_cert_pem" -noout \
    -enddate 2> /dev/null | sed 's/^notAfter=//' || true)
  jq -n \
    --arg name "$_cw_cert_name" \
    --arg sha256 "$_cw_cert_fp" \
    --arg subject "$_cw_cert_subject" \
    --arg issuer "$_cw_cert_issuer" \
    --arg not_after "$_cw_cert_not_after" \
    '{name: $name, sha256: $sha256, subject: $subject,
      issuer: $issuer, not_after: $not_after}' \
    > "$CW_E2E_RUN_DIR/certificates/$_cw_cert_name.json"
}

cw_record_issued() {
  _cw_issued_id=$1
  _cw_issued_json=$(cw_etcdctl get \
    "/certwarden/issued/$_cw_issued_id" --print-value-only 2> /dev/null) ||
    return 1
  [ -n "$_cw_issued_json" ] || return 1
  _cw_issued_chain=$(printf '%s' "$_cw_issued_json" |
    jq -r '.fullchain // empty')
  _cw_issued_fp=$(printf '%s' "$_cw_issued_chain" |
    openssl x509 -noout -fingerprint -sha256 2> /dev/null |
    sed 's/^.*=//' || true)
  _cw_issued_subject=$(printf '%s' "$_cw_issued_chain" |
    openssl x509 -noout -subject -nameopt RFC2253 2> /dev/null |
    sed 's/^subject=//' || true)
  _cw_issued_not_after=$(printf '%s' "$_cw_issued_chain" |
    openssl x509 -noout -enddate 2> /dev/null |
    sed 's/^notAfter=//' || true)
  _cw_issued_lease=$(cw_etcdctl get \
    "/certwarden/issued/$_cw_issued_id" --write-out=json 2> /dev/null |
    jq -r 'if (.kvs | length) == 1 then (.kvs[0].lease // 0) else 0 end' \
      2> /dev/null || printf '0')
  mkdir -p "$CW_E2E_RUN_DIR/issued"
  printf '%s' "$_cw_issued_json" | jq \
    --arg id "$_cw_issued_id" \
    --arg lease "${_cw_issued_lease:-0}" \
    --arg fp "$_cw_issued_fp" \
    --arg subject "$_cw_issued_subject" \
    --arg not_after "$_cw_issued_not_after" \
    '{
      id: $id,
      recorded_at: .recorded_at,
      key_bytes: ((.key // "") | length),
      fullchain_bytes: ((.fullchain // "") | length),
      fullchain_sha256: $fp,
      subject: $subject,
      not_after: $not_after,
      lease: ($lease | tonumber? // 0),
      has_private_key: (((.key // "") | length) > 0)
    }' > "$CW_E2E_RUN_DIR/issued/$_cw_issued_id.json"
}

cw_record_lock() {
  mkdir -p "$CW_E2E_RUN_DIR/locks"
  _cw_lock_value=$(cw_etcdctl get /locks/certwarden --print-value-only \
    2> /dev/null || true)
  if [ -z "$_cw_lock_value" ]; then
    jq -n '{state: "clear"}' > "$CW_E2E_RUN_DIR/locks/certwarden.json"
  else
    jq -n --arg marker "$_cw_lock_value" \
      '{state: "held", marker: $marker}' \
      > "$CW_E2E_RUN_DIR/locks/certwarden.json"
  fi
}

cw_record_apisix() {
  _cw_apisix_id=$1
  mkdir -p "$CW_E2E_RUN_DIR/apisix"
  if _cw_apisix_json=$(cw_admin_request "$CW_E2E_ADMIN_KEY" \
    "/apisix/admin/ssls/$_cw_apisix_id"); then
    _cw_apisix_cert=$(printf '%s' "$_cw_apisix_json" |
      jq -r '.value.cert // empty')
    _cw_apisix_fp=$(printf '%s' "$_cw_apisix_cert" |
      openssl x509 -noout -fingerprint -sha256 2> /dev/null |
      sed 's/^.*=//' || true)
    printf '%s' "$_cw_apisix_json" | jq \
      --arg id "$_cw_apisix_id" \
      --arg fp "$_cw_apisix_fp" \
      '{
        id: (.value.id // $id),
        snis: (.value.snis // (if .value.sni then [.value.sni] else [] end)),
        status: (.value.status // null),
        cert_sha256: $fp,
        has_private_key: (((.value.key // "") | length) > 0)
      }' > "$CW_E2E_RUN_DIR/apisix/ssl-$_cw_apisix_id.json"
  else
    jq -n --arg id "$_cw_apisix_id" \
      '{id: $id, present: false}' \
      > "$CW_E2E_RUN_DIR/apisix/ssl-$_cw_apisix_id.json"
  fi
}

cw_service_container_id() {
  cw_compose ps -q "$1" 2> /dev/null | sed '/^$/d' | head -n 1
}

cw_service_started_at() {
  _cw_started_id=$(cw_service_container_id "$1")
  [ -n "$_cw_started_id" ] || return 1
  docker inspect --format '{{.State.StartedAt}}' "$_cw_started_id" 2> /dev/null
}

cw_project_volumes() {
  docker volume ls \
    --filter "label=com.docker.compose.project=$CW_E2E_PROJECT" \
    --format '{{.Name}}' 2> /dev/null | sed '/^$/d' | sort
}

cw_state_snapshot() {
  _cw_snapshot_name=$1
  _cw_snapshot_dir=$CW_E2E_RUN_DIR/persistence
  mkdir -p "$_cw_snapshot_dir" "$CW_E2E_TMP"
  _cw_snapshot_cert=$CW_E2E_TMP/snapshot-$_cw_snapshot_name.pem
  _cw_snapshot_fp=
  if cw_fetch_cert alpha.certwarden.test "$_cw_snapshot_cert" &&
    [ -s "$_cw_snapshot_cert" ]; then
    _cw_snapshot_fp=$(cw_fingerprint "$_cw_snapshot_cert" 2> /dev/null || true)
    cw_record_cert "snapshot-$_cw_snapshot_name" "$_cw_snapshot_cert" || true
  fi
  _cw_snapshot_issued_json=$(cw_etcdctl get \
    /certwarden/issued/1 --print-value-only 2> /dev/null || true)
  _cw_snapshot_recorded=0
  if [ -n "$_cw_snapshot_issued_json" ]; then
    _cw_snapshot_recorded=$(printf '%s' "$_cw_snapshot_issued_json" |
      jq -r '.recorded_at // 0' 2> /dev/null || printf '0')
    cw_record_issued 1 || true
  fi
  _cw_snapshot_ssl_json=$(cw_admin_request "$CW_E2E_ADMIN_KEY" \
    /apisix/admin/ssls/1 2> /dev/null || true)
  _cw_snapshot_ssl_present=false
  _cw_snapshot_update=0
  if [ -n "$_cw_snapshot_ssl_json" ]; then
    _cw_snapshot_ssl_present=true
    _cw_snapshot_update=$(printf '%s' "$_cw_snapshot_ssl_json" |
      jq -r '.value.update_time // 0' 2> /dev/null || printf '0')
    cw_record_apisix 1 || true
  fi
  _cw_snapshot_etcd_id=$(cw_service_container_id etcd || true)
  _cw_snapshot_apisix_id=$(cw_service_container_id apisix || true)
  _cw_snapshot_etcd_started=$(cw_service_started_at etcd || true)
  _cw_snapshot_apisix_started=$(cw_service_started_at apisix || true)
  _cw_snapshot_volumes=$(cw_project_volumes |
    jq -Rsc 'split("\n") | map(select(length > 0))' 2> /dev/null ||
    printf '[]')
  jq -n \
    --arg name "$_cw_snapshot_name" \
    --arg observed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg serving_sha256 "$_cw_snapshot_fp" \
    --argjson issued_recorded_at "${_cw_snapshot_recorded:-0}" \
    --argjson ssl_present "$_cw_snapshot_ssl_present" \
    --argjson ssl_update_time "${_cw_snapshot_update:-0}" \
    --arg etcd_container "$_cw_snapshot_etcd_id" \
    --arg apisix_container "$_cw_snapshot_apisix_id" \
    --arg etcd_started_at "$_cw_snapshot_etcd_started" \
    --arg apisix_started_at "$_cw_snapshot_apisix_started" \
    --argjson volumes "$_cw_snapshot_volumes" \
    '{
      name: $name,
      observed_at: $observed_at,
      serving_sha256: $serving_sha256,
      issued_recorded_at: $issued_recorded_at,
      ssl_present: $ssl_present,
      ssl_update_time: $ssl_update_time,
      etcd_container: $etcd_container,
      apisix_container: $apisix_container,
      etcd_started_at: $etcd_started_at,
      apisix_started_at: $apisix_started_at,
      volumes: $volumes
    }' > "$_cw_snapshot_dir/$_cw_snapshot_name.json"
}

cw_snapshot_field() {
  jq -r "$2 // empty" "$1" 2> /dev/null
}

cw_assert_snapshot_preserved() {
  _cw_preserve_before=$1
  _cw_preserve_after=$2
  if [ ! -f "$_cw_preserve_before" ] || [ ! -f "$_cw_preserve_after" ]; then
    cw_fail "state snapshot is missing"
    return 1
  fi
  _cw_preserve_before_fp=$(cw_snapshot_field "$_cw_preserve_before" \
    .serving_sha256)
  _cw_preserve_after_fp=$(cw_snapshot_field "$_cw_preserve_after" \
    .serving_sha256)
  if [ -z "$_cw_preserve_before_fp" ] ||
    [ "$_cw_preserve_before_fp" != "$_cw_preserve_after_fp" ]; then
    cw_fail "serving Certificate fingerprint changed"
    return 1
  fi
  _cw_preserve_before_issued=$(cw_snapshot_field "$_cw_preserve_before" \
    .issued_recorded_at)
  _cw_preserve_after_issued=$(cw_snapshot_field "$_cw_preserve_after" \
    .issued_recorded_at)
  if [ -z "$_cw_preserve_before_issued" ] ||
    [ "$_cw_preserve_before_issued" != "$_cw_preserve_after_issued" ]; then
    cw_fail "issued copy recorded_at changed"
    return 1
  fi
  _cw_preserve_before_update=$(cw_snapshot_field "$_cw_preserve_before" \
    .ssl_update_time)
  _cw_preserve_after_update=$(cw_snapshot_field "$_cw_preserve_after" \
    .ssl_update_time)
  if [ -z "$_cw_preserve_before_update" ] ||
    [ -z "$_cw_preserve_after_update" ] ||
    [ "$_cw_preserve_before_update" = 0 ] ||
    [ "$_cw_preserve_after_update" = 0 ] ||
    [ "$_cw_preserve_before_update" != "$_cw_preserve_after_update" ]; then
    cw_fail "SSL resource update_time changed (Admin write)"
    return 1
  fi
}

cw_assert_snapshot_reinitialized() {
  _cw_reinit_before=$1
  _cw_reinit_after=$2
  if [ ! -f "$_cw_reinit_before" ] || [ ! -f "$_cw_reinit_after" ]; then
    cw_fail "state snapshot is missing"
    return 1
  fi
  _cw_reinit_before_fp=$(cw_snapshot_field "$_cw_reinit_before" \
    .serving_sha256)
  _cw_reinit_after_fp=$(cw_snapshot_field "$_cw_reinit_after" \
    .serving_sha256)
  if [ -z "$_cw_reinit_before_fp" ] || [ -z "$_cw_reinit_after_fp" ] ||
    [ "$_cw_reinit_before_fp" = "$_cw_reinit_after_fp" ]; then
    cw_fail "serving Certificate fingerprint did not change"
    return 1
  fi
  _cw_reinit_before_issued=$(cw_snapshot_field "$_cw_reinit_before" \
    .issued_recorded_at)
  _cw_reinit_after_issued=$(cw_snapshot_field "$_cw_reinit_after" \
    .issued_recorded_at)
  case $_cw_reinit_before_issued in
    '' | *[!0-9]*)
      cw_fail "issued copy recorded_at is invalid"; return 1
      ;;
  esac
  case $_cw_reinit_after_issued in
    '' | *[!0-9]*)
      cw_fail "issued copy recorded_at is invalid"; return 1
      ;;
  esac
  if [ "$_cw_reinit_after_issued" -le "$_cw_reinit_before_issued" ]; then
    cw_fail "issued copy recorded_at did not advance"
    return 1
  fi
}

cw_record_etcd() {
  mkdir -p "$CW_E2E_RUN_DIR/etcd"
  _cw_etcd_health=$(curl --silent --show-error \
    "http://127.0.0.1:$CW_E2E_ETCD_PORT/health" 2> /dev/null || true)
  if [ -n "$_cw_etcd_health" ]; then
    printf '%s' "$_cw_etcd_health" | jq . \
      > "$CW_E2E_RUN_DIR/etcd/health.json" 2> /dev/null ||
      printf '%s\n' "$_cw_etcd_health" > "$CW_E2E_RUN_DIR/etcd/health.txt"
  fi
  cw_etcdctl endpoint status --write-out=json \
    > "$CW_E2E_RUN_DIR/etcd/status.json" 2> /dev/null || true
}

cw_collect_logs() {
  mkdir -p "$CW_E2E_RUN_DIR/logs"
  _cw_logs_tmp=$CW_E2E_TMP/compose-logs.txt
  if cw_compose logs --no-color > "$_cw_logs_tmp" 2>&1; then
    cw_sanitize_stream < "$_cw_logs_tmp" > "$CW_E2E_RUN_DIR/logs/compose.log"
  else
    cw_sanitize_stream < "$_cw_logs_tmp" > "$CW_E2E_RUN_DIR/logs/compose.log" || true
  fi
  rm -f "$_cw_logs_tmp"
}

cw_scrub_evidence() {
  [ -n "${CW_E2E_RUN_DIR:-}" ] && [ -d "$CW_E2E_RUN_DIR" ] || return 0
  mkdir -p "$CW_E2E_RUN_DIR/security"
  _cw_scrub_tmp=$CW_E2E_RUN_DIR/security/.private-key-scan.tmp
  : > "$_cw_scrub_tmp"
  find "$CW_E2E_RUN_DIR" -type f \
    ! -path '*/security/*' \
    ! -name 'manifest.json' ! -name 'manifest.json.tmp' \
    -print 2> /dev/null |
    while IFS= read -r _cw_scrub_file; do
      if grep -q -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' \
        "$_cw_scrub_file" 2> /dev/null; then
        rm -f "$_cw_scrub_file"
        printf 'removed %s\n' "${_cw_scrub_file#"$CW_E2E_RUN_DIR"/}" \
          >> "$_cw_scrub_tmp"
      fi
    done
  if [ -s "$_cw_scrub_tmp" ]; then
    {
      printf 'private key scan: removed\n'
      cat "$_cw_scrub_tmp"
    } > "$CW_E2E_RUN_DIR/security/private-key-scan.txt"
  else
    printf 'private key scan: clean\n' \
      > "$CW_E2E_RUN_DIR/security/private-key-scan.txt"
  fi
  rm -f "$_cw_scrub_tmp"
}

cw_record_feature() {
  _cw_feature_name=$1
  _cw_feature_rc=$2
  _cw_feature_started=$3
  _cw_feature_timeout=${4:-${CW_E2E_FEATURE_TIMEOUT_SECONDS:-900}}
  _cw_feature_started_epoch=${5:-0}
  case $_cw_feature_timeout in
    '' | *[!0-9]*) _cw_feature_timeout=900 ;;
  esac
  case $_cw_feature_started_epoch in
    '' | *[!0-9]*) _cw_feature_started_epoch=0 ;;
  esac
  _cw_feature_duration=0
  if [ "$_cw_feature_started_epoch" -gt 0 ]; then
    _cw_feature_duration=$(($(date +%s) - _cw_feature_started_epoch))
  fi
  mkdir -p "$CW_E2E_RUN_DIR/features"
  jq -n --arg name "$_cw_feature_name" \
    --argjson rc "$_cw_feature_rc" \
    --arg started_at "$_cw_feature_started" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson duration_seconds "$_cw_feature_duration" \
    --argjson timeout_seconds "$_cw_feature_timeout" \
    '{name: $name, rc: $rc, result: (if $rc == 0 then "success" else "failure" end),
      started_at: $started_at, finished_at: $finished_at,
      duration_seconds: $duration_seconds,
      timeout_seconds: $timeout_seconds}' \
    > "$CW_E2E_RUN_DIR/features/$_cw_feature_name.json"
}

cw_manifest_write() {
  _cw_manifest_rc=${1:-0}
  _cw_manifest_command=${2:-unknown}
  [ -n "${CW_E2E_RUN_DIR:-}" ] || return 0
  mkdir -p "$CW_E2E_RUN_DIR"
  cw_scrub_evidence || true
  _cw_manifest_result=failure
  [ "$_cw_manifest_rc" -eq 0 ] && _cw_manifest_result=success
  # Large evidence collections must not travel through argv: a full
  # nightly/manual matrix can exceed Linux's per-argument limit.
  _cw_manifest_tmp=$(mktemp -d \
    "${TMPDIR:-/tmp}/certwarden-manifest.XXXXXX") || return 1
  : > "$_cw_manifest_tmp/cycles.json"
  for _cw_manifest_rc_file in "$CW_E2E_RUN_DIR"/cycles/*.rc; do
    [ -f "$_cw_manifest_rc_file" ] || continue
    _cw_manifest_name=${_cw_manifest_rc_file##*/}
    _cw_manifest_name=${_cw_manifest_name%.rc}
    _cw_manifest_cycle_rc=$(cat "$_cw_manifest_rc_file")
    jq -n --arg name "$_cw_manifest_name" \
      --argjson rc "${_cw_manifest_cycle_rc:-0}" \
      '{name: $name, rc: $rc}' >> "$_cw_manifest_tmp/cycles.json"
  done
  : > "$_cw_manifest_tmp/certificates.json"
  for _cw_manifest_cert_file in "$CW_E2E_RUN_DIR"/certificates/*.json; do
    [ -f "$_cw_manifest_cert_file" ] || continue
    cat "$_cw_manifest_cert_file" >> "$_cw_manifest_tmp/certificates.json"
  done
  _cw_manifest_doctor_rc=null
  if [ -f "$CW_E2E_RUN_DIR/doctor/doctor.rc" ]; then
    _cw_manifest_doctor_rc=$(cat "$CW_E2E_RUN_DIR/doctor/doctor.rc")
  fi
  : > "$_cw_manifest_tmp/files.json"
  (
    cd "$CW_E2E_RUN_DIR" && find . -type f \
      ! -name manifest.json ! -name manifest.json.tmp \
      ! -path './state/tmp/*' | sort |
      while IFS= read -r _cw_manifest_file; do
        _cw_manifest_sum=$(sha256sum "$_cw_manifest_file" | awk '{print $1}')
        jq -n --arg path "${_cw_manifest_file#./}" \
          --arg sha256 "$_cw_manifest_sum" \
          '{path: $path, sha256: $sha256}'
      done
  ) >> "$_cw_manifest_tmp/files.json"
  _cw_manifest_ports=$(jq -n \
    --arg pebble "$CW_E2E_PEBBLE_PORT" \
    --arg pebble_mgmt "$CW_E2E_PEBBLE_MGMT_PORT" \
    --arg challtestsrv_dns "$CW_E2E_CHALLTESTSRV_DNS_PORT" \
    --arg challtestsrv_http "$CW_E2E_CHALLTESTSRV_HTTP_PORT" \
    --arg etcd "$CW_E2E_ETCD_PORT" \
    --arg apisix_admin "$CW_E2E_APISIX_ADMIN_PORT" \
    --arg apisix_ssl "$CW_E2E_APISIX_SSL_PORT" \
    '{pebble: $pebble, pebble_mgmt: $pebble_mgmt, challtestsrv_dns: $challtestsrv_dns, challtestsrv_http: $challtestsrv_http, etcd: $etcd, apisix_admin: $apisix_admin, apisix_ssl: $apisix_ssl}')
  _cw_manifest_extra={}
  if command -v cw_manifest_extra > /dev/null 2>&1; then
    _cw_manifest_extra=$(cw_manifest_extra 2> /dev/null) ||
      _cw_manifest_extra='{}'
  fi
  [ -n "$_cw_manifest_extra" ] || _cw_manifest_extra='{}'
  _cw_manifest_jq_rc=0
  jq -n \
    --arg topology "${CW_E2E_TOPOLOGY:-single-node-bridge}" \
    --argjson simulation "${CW_E2E_SIMULATION:-true}" \
    --argjson extra "$_cw_manifest_extra" \
    --arg run_id "${CW_E2E_RUN_ID:-}" \
    --arg project "${CW_E2E_PROJECT:-}" \
    --arg command "$_cw_manifest_command" \
    --arg result "$_cw_manifest_result" \
    --argjson exit_code "$_cw_manifest_rc" \
    --arg created_at "${CW_E2E_CREATED_AT:-}" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson owned "${CW_E2E_OWNED:-0}" \
    --slurpfile cycles "$_cw_manifest_tmp/cycles.json" \
    --slurpfile certificates "$_cw_manifest_tmp/certificates.json" \
    --argjson doctor_rc "$_cw_manifest_doctor_rc" \
    --slurpfile files "$_cw_manifest_tmp/files.json" \
    --argjson ports "$_cw_manifest_ports" \
    '{
      run_id: $run_id,
      project: $project,
      command: $command,
      result: $result,
      exit_code: $exit_code,
      created_at: $created_at,
      finished_at: $finished_at,
      owned: ($owned == 1),
      topology: $topology,
      simulation: $simulation,
      ports: $ports,
      cycles: $cycles,
      certificates: $certificates,
      doctor: {rc: $doctor_rc},
      files: $files
    } + $extra' > "$CW_E2E_RUN_DIR/manifest.json.tmp" || _cw_manifest_jq_rc=$?
  rm -rf "$_cw_manifest_tmp"
  [ "$_cw_manifest_jq_rc" -eq 0 ] || return "$_cw_manifest_jq_rc"
  mv "$CW_E2E_RUN_DIR/manifest.json.tmp" "$CW_E2E_RUN_DIR/manifest.json"
}

cw_doctor_build() {
  _cw_doctor_image=$(docker image inspect --format '{{.Id}}' \
    certwarden:e2e 2> /dev/null) || return 1
  [ -n "$_cw_doctor_image" ] || return 1
  _cw_doctor_build_file=$CW_E2E_RUN_DIR/up/build.json
  if [ ! -f "$_cw_doctor_build_file" ]; then
    printf '     expected build metadata is missing: %s\n' \
      "$_cw_doctor_build_file"
    return 1
  fi
  _cw_doctor_expected=$(jq -r '.id // empty' \
    "$_cw_doctor_build_file" 2> /dev/null) || return 1
  if [ -z "$_cw_doctor_expected" ]; then
    printf '     expected build id is missing from %s\n' \
      "$_cw_doctor_build_file"
    return 1
  fi
  if [ "$_cw_doctor_image" != "$_cw_doctor_expected" ]; then
    printf '     certwarden:e2e %s does not match expected %s\n' \
      "$_cw_doctor_image" "$_cw_doctor_expected"
    return 1
  fi
  printf '     certwarden:e2e %s matches up/build.json\n' \
    "$_cw_doctor_image"
}

cw_doctor_project() {
  _cw_doctor_containers=$(cw_project_containers)
  if [ -z "$_cw_doctor_containers" ]; then
    printf '     no containers for project %s\n' "$CW_E2E_PROJECT"
    [ "${CW_E2E_STARTED:-0}" = 1 ] && return 1
    return 0
  fi
  if [ "${CW_E2E_OWNED:-0}" != 1 ]; then
    printf '     project %s exists but this run does not own it\n' \
      "$CW_E2E_PROJECT"
    return 1
  fi
  printf '%s\n' "$_cw_doctor_containers" | while IFS= read -r _cw_doctor_line; do
    printf '     %s\n' "$_cw_doctor_line"
  done
}

cw_doctor_port() {
  _cw_doctor_port_name=$1
  _cw_doctor_port_number=$2
  _cw_doctor_port_proto=$3
  _cw_doctor_owner=$(cw_port_owner "$_cw_doctor_port_number" \
    "$_cw_doctor_port_proto") || _cw_doctor_owner=
  case $_cw_doctor_owner in
    "$CW_E2E_PROJECT "*)
      printf '     %s port %s/%s owned by %s\n' \
        "$_cw_doctor_port_name" "$_cw_doctor_port_number" \
        "$_cw_doctor_port_proto" "$_cw_doctor_owner"
      return 0
      ;;
    '')
      if [ "${CW_E2E_STARTED:-0}" = 1 ]; then
        printf '     %s port %s/%s is not listening\n' \
          "$_cw_doctor_port_name" "$_cw_doctor_port_number" \
          "$_cw_doctor_port_proto"
        return 1
      fi
      printf '     %s port %s/%s is free\n' \
        "$_cw_doctor_port_name" "$_cw_doctor_port_number" \
        "$_cw_doctor_port_proto"
      return 0
      ;;
    *)
      printf '     %s port %s/%s has foreign owner %s\n' \
        "$_cw_doctor_port_name" "$_cw_doctor_port_number" \
        "$_cw_doctor_port_proto" "$_cw_doctor_owner"
      return 1
      ;;
  esac
}

cw_doctor_admin() {
  _cw_doctor_admin_code=$(cw_admin_status "$CW_E2E_ADMIN_KEY" \
    /apisix/admin/ssls/1)
  _cw_doctor_viewer_code=$(cw_admin_status "$CW_E2E_VIEWER_KEY" \
    /apisix/admin/ssls/1)
  _cw_doctor_bad_code=$(cw_admin_status bad /apisix/admin/ssls/1)
  printf '     admin=%s viewer=%s invalid=%s\n' \
    "$_cw_doctor_admin_code" "$_cw_doctor_viewer_code" \
    "$_cw_doctor_bad_code"
  { [ "$_cw_doctor_admin_code" = 200 ] || [ "$_cw_doctor_admin_code" = 404 ]; } ||
    return 1
  { [ "$_cw_doctor_viewer_code" = 200 ] || [ "$_cw_doctor_viewer_code" = 404 ]; } ||
    return 1
  [ "$_cw_doctor_bad_code" = 401 ] || [ "$_cw_doctor_bad_code" = 403 ]
}

cw_doctor_checks() {
  _cw_doctor_failures=0
  _cw_doctor_run() {
    _cw_doctor_name=$1
    shift
    printf 'check: %s\n' "$_cw_doctor_name"
    if "$@"; then
      printf 'ok: %s\n' "$_cw_doctor_name"
    else
      printf 'fail: %s\n' "$_cw_doctor_name"
      _cw_doctor_failures=$((_cw_doctor_failures + 1))
    fi
  }
  _cw_doctor_run build cw_doctor_build
  _cw_doctor_run 'compose project' cw_doctor_project
  _cw_doctor_run 'pebble port' cw_doctor_port pebble \
    "$CW_E2E_PEBBLE_PORT" tcp
  _cw_doctor_run 'pebble management port' cw_doctor_port pebble-mgmt \
    "$CW_E2E_PEBBLE_MGMT_PORT" tcp
  _cw_doctor_run 'challtestsrv DNS port' cw_doctor_port challtestsrv-dns \
    "$CW_E2E_CHALLTESTSRV_DNS_PORT" udp
  _cw_doctor_run 'challtestsrv HTTP port' cw_doctor_port challtestsrv-http \
    "$CW_E2E_CHALLTESTSRV_HTTP_PORT" tcp
  _cw_doctor_run 'etcd port' cw_doctor_port etcd "$CW_E2E_ETCD_PORT" tcp
  _cw_doctor_run 'APISIX Admin port' cw_doctor_port apisix-admin \
    "$CW_E2E_APISIX_ADMIN_PORT" tcp
  _cw_doctor_run 'APISIX serving port' cw_doctor_port apisix-ssl \
    "$CW_E2E_APISIX_SSL_PORT" tcp
  _cw_doctor_run 'Admin authentication' cw_doctor_admin
  _cw_doctor_run Pebble cw_check_pebble
  _cw_doctor_run challtestsrv cw_check_challtestsrv
  _cw_doctor_run etcd cw_check_etcd
  _cw_doctor_run APISIX cw_check_apisix
  if [ "$_cw_doctor_failures" -eq 0 ]; then
    printf 'doctor ok\n'
    return 0
  fi
  printf 'doctor failed: %s check(s)\n' "$_cw_doctor_failures"
  return 1
}

cw_doctor() {
  mkdir -p "$CW_E2E_RUN_DIR/doctor"
  _cw_doctor_rc=0
  cw_doctor_checks > "$CW_E2E_RUN_DIR/doctor/doctor.txt" 2>&1 ||
    _cw_doctor_rc=$?
  printf '%s\n' "$_cw_doctor_rc" > "$CW_E2E_RUN_DIR/doctor/doctor.rc"
  _cw_doctor_result=failure
  [ "$_cw_doctor_rc" -eq 0 ] && _cw_doctor_result=success
  jq -n --argjson rc "$_cw_doctor_rc" \
    --arg result "$_cw_doctor_result" \
    --arg output "$(cat "$CW_E2E_RUN_DIR/doctor/doctor.txt")" \
    '{rc: $rc, result: $result, output: $output}' \
    > "$CW_E2E_RUN_DIR/doctor/doctor.json"
  cat "$CW_E2E_RUN_DIR/doctor/doctor.txt"
  return "$_cw_doctor_rc"
}

cw_up_start() {
  mkdir -p "$CW_E2E_RUN_DIR/up"
  _cw_up_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_up_rc=0
  _cw_up_foreign=$(cw_project_containers)
  if [ -n "$_cw_up_foreign" ] && [ "${CW_E2E_OWNED:-0}" != 1 ]; then
    cw_log "compose project $CW_E2E_PROJECT already exists and is not owned"
    _cw_up_rc=1
  else
    CW_E2E_OWNED=1
    CW_E2E_STARTED=1
    export CW_E2E_OWNED CW_E2E_STARTED
    if [ "${CW_E2E_ALL_ACTIVE:-0}" = 1 ]; then
      CW_E2E_ALL_OWNS=1
      export CW_E2E_ALL_OWNS
    fi
    cw_state_write
    cw_compose build certwarden || _cw_up_rc=$?
    if [ "$_cw_up_rc" -eq 0 ]; then
      docker image inspect --format '{{json .}}' certwarden:e2e 2> /dev/null |
        jq '{id: .Id, tags: .RepoTags, created: .Created}' \
          > "$CW_E2E_RUN_DIR/up/build.json" 2> /dev/null || true
      cw_compose up -d etcd pebble challtestsrv || _cw_up_rc=$?
    fi
    if [ "$_cw_up_rc" -eq 0 ]; then
      cw_wait_for etcd cw_check_etcd || _cw_up_rc=$?
    fi
    if [ "$_cw_up_rc" -eq 0 ]; then
      cw_wait_for challtestsrv cw_check_challtestsrv || _cw_up_rc=$?
    fi
    if [ "$_cw_up_rc" -eq 0 ]; then
      cw_wait_for Pebble cw_check_pebble || _cw_up_rc=$?
    fi
    if [ "$_cw_up_rc" -eq 0 ]; then
      cw_compose up -d apisix || _cw_up_rc=$?
    fi
    if [ "$_cw_up_rc" -eq 0 ]; then
      cw_wait_for APISIX cw_check_apisix || _cw_up_rc=$?
    fi
  fi
  jq -n --arg started_at "$_cw_up_started_at" \
    --argjson rc "$_cw_up_rc" \
    --arg project "$CW_E2E_PROJECT" \
    '{started_at: $started_at, rc: $rc, project: $project}' \
    > "$CW_E2E_RUN_DIR/up/result.json"
  if [ "$_cw_up_rc" -ne 0 ]; then
    cw_collect_logs || true
    cw_manifest_write "$_cw_up_rc" up || true
    return "$_cw_up_rc"
  fi
  cw_manifest_write 0 up || true
  return 0
}

cw_cmd_up() {
  _cw_up_mode=${1:-}
  _cw_up_explicit=0
  if [ -n "${CW_E2E_RUN_DIR:-}" ] || [ -n "${CW_E2E_RUN_ID:-}" ]; then
    _cw_up_explicit=1
  fi
  _cw_up_env_snapshot=$(mktemp "${TMPDIR:-/tmp}/certwarden-e2e-env.XXXXXX")
  cw_env_snapshot "$_cw_up_env_snapshot"
  if [ "$_cw_up_mode" = --new ]; then
    if cw_run_open && [ "${CW_E2E_STARTED:-0}" = 1 ]; then
      rm -f "$_cw_up_env_snapshot"
      cw_fail "run $CW_E2E_RUN_ID is active; run down first"
      return 1
    fi
    cw_env_restore "$_cw_up_env_snapshot"
    rm -f "$_cw_up_env_snapshot"
    CW_E2E_RUN_DIR=
    CW_E2E_RUN_ID=
    CW_E2E_PROJECT=
    CW_E2E_TMP=
    CW_E2E_OWNED=0
    CW_E2E_STARTED=0
    export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT CW_E2E_TMP
    export CW_E2E_OWNED CW_E2E_STARTED
    cw_run_new
  elif cw_run_open && [ "${CW_E2E_STARTED:-0}" = 1 ]; then
    rm -f "$_cw_up_env_snapshot"
    :
  elif [ "$_cw_up_explicit" = 1 ]; then
    cw_env_restore "$_cw_up_env_snapshot"
    rm -f "$_cw_up_env_snapshot"
    cw_run_new
  else
    cw_env_restore "$_cw_up_env_snapshot"
    rm -f "$_cw_up_env_snapshot"
    CW_E2E_RUN_DIR=
    CW_E2E_RUN_ID=
    CW_E2E_PROJECT=
    CW_E2E_TMP=
    CW_E2E_OWNED=0
    CW_E2E_STARTED=0
    export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT CW_E2E_TMP
    export CW_E2E_OWNED CW_E2E_STARTED
    cw_run_new
  fi
  _cw_up_log_tmp=${CW_E2E_TMP:-${TMPDIR:-/tmp}}/up.log
  _cw_up_rc=0
  cw_up_start > "$_cw_up_log_tmp" 2>&1 || _cw_up_rc=$?
  cw_sanitize_stream < "$_cw_up_log_tmp" > "$CW_E2E_RUN_DIR/up.log"
  printf '%s\n' "$_cw_up_rc" > "$CW_E2E_RUN_DIR/up.exit"
  cat "$CW_E2E_RUN_DIR/up.log"
  rm -f "$_cw_up_log_tmp"
  cw_manifest_write "$_cw_up_rc" up || true
  return "$_cw_up_rc"
}

cw_feature_issuance() {
  cw_run_cycle cycle-1 || return 1
  cw_assert_no_cloudflare "$CW_E2E_RUN_DIR/cycles/cycle-1.log" || return 1
  cw_wait_cert alpha.certwarden.test "$CW_E2E_TMP/first.pem" || return 1
  cw_assert_domains "$CW_E2E_TMP/first.pem" \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_assert_p384 "$CW_E2E_TMP/first.pem" || return 1
  cw_assert_short_lived "$CW_E2E_TMP/first.pem" || return 1
  cw_record_cert first "$CW_E2E_TMP/first.pem" || return 1
  cw_assert_issued_copy 1 || return 1
  cw_record_issued 1 || return 1
  cw_assert_lock_clear || return 1
  cw_record_lock
}

cw_feature_renewal() {
  cw_wait_cert alpha.certwarden.test "$CW_E2E_TMP/before-renewal.pem" || return 1
  cw_record_cert before-renewal "$CW_E2E_TMP/before-renewal.pem" || return 1
  _cw_first_fingerprint=$(cw_fingerprint "$CW_E2E_TMP/before-renewal.pem") ||
    return 1
  cw_run_cycle cycle-2 || return 1
  cw_assert_no_cloudflare "$CW_E2E_RUN_DIR/cycles/cycle-2.log" || return 1
  _cw_renew_i=0
  while :; do
    if cw_fetch_cert alpha.certwarden.test "$CW_E2E_TMP/second.pem" &&
      [ -s "$CW_E2E_TMP/second.pem" ] &&
      _cw_second_fingerprint=$(cw_fingerprint "$CW_E2E_TMP/second.pem") &&
      [ "$_cw_second_fingerprint" != "$_cw_first_fingerprint" ]; then
      break
    fi
    _cw_renew_i=$((_cw_renew_i + 1))
    if [ "$_cw_renew_i" -gt 60 ]; then
      cw_fail "second Cycle did not replace the serving Certificate"
      return 1
    fi
    sleep 1
  done
  cw_assert_domains "$CW_E2E_TMP/second.pem" \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_assert_p384 "$CW_E2E_TMP/second.pem" || return 1
  cw_assert_short_lived "$CW_E2E_TMP/second.pem" || return 1
  cw_record_cert second "$CW_E2E_TMP/second.pem" || return 1
  cw_assert_lock_clear || return 1
  cw_record_lock
}

cw_feature_recovery() {
  # ADR 0004: ACME can succeed while the SSL resource PUT fails. The next
  # Cycle must recover from the issued copy after the CA is unreachable.
  _cw_recovery_issue_rc=0
  cw_run_cycle recovery-issue \
    -e APISIX_ADMIN_URL=http://apisix:9180/apisix/admin/ssls/2 \
    -e APISIX_ADMIN_KEY=e2e-viewer-key \
    -e DOMAINS=recovery.certwarden.test || _cw_recovery_issue_rc=$?
  [ "$_cw_recovery_issue_rc" -ne 0 ] || {
    cw_fail "viewer Admin key unexpectedly deployed the SSL resource"
    return 1
  }
  cw_assert_issued_copy 2 || return 1
  cw_record_issued 2 || return 1
  cw_assert_lock_clear || return 1

  cw_compose stop pebble challtestsrv || return 1
  cw_run_cycle recovery-deploy \
    -e APISIX_ADMIN_URL=http://apisix:9180/apisix/admin/ssls/2 \
    -e APISIX_ADMIN_KEY=e2e-admin-key \
    -e DOMAINS=recovery.certwarden.test || return 1
  cw_wait_cert recovery.certwarden.test "$CW_E2E_TMP/recovery.pem" || return 1
  cw_assert_domains "$CW_E2E_TMP/recovery.pem" \
    recovery.certwarden.test || return 1
  cw_record_cert recovery "$CW_E2E_TMP/recovery.pem" || return 1
  cw_assert_lock_clear || return 1
  cw_record_lock
}

cw_ensure_serving() {
  _cw_ensure_cert=$CW_E2E_TMP/ensure-serving.pem
  mkdir -p "$CW_E2E_TMP"
  if cw_fetch_cert alpha.certwarden.test "$_cw_ensure_cert" &&
    [ -s "$_cw_ensure_cert" ] &&
    openssl x509 -in "$_cw_ensure_cert" -noout \
      -checkhost alpha.certwarden.test > /dev/null 2>&1; then
    _cw_ensure_issued=$(cw_etcdctl get \
      /certwarden/issued/1 --print-value-only 2> /dev/null || true)
    [ -n "$_cw_ensure_issued" ] && return 0
  fi
  cw_feature_issuance
}

cw_run_keep_check() {
  _cw_keep_check_name=$1
  _cw_keep_check_before=$2
  case $_cw_keep_check_before in
    */*) ;;
    *) _cw_keep_check_before=$CW_E2E_RUN_DIR/persistence/$_cw_keep_check_before.json ;;
  esac
  _cw_keep_check_rc=0
  cw_run_cycle_keep "$_cw_keep_check_name" || _cw_keep_check_rc=$?
  _cw_keep_check_log=$CW_E2E_RUN_DIR/cycles/$_cw_keep_check_name.log
  _cw_keep_check_acme=false
  if ! cw_assert_no_acme_log "$_cw_keep_check_log"; then
    _cw_keep_check_acme=true
  fi
  _cw_keep_check_lock=false
  if cw_assert_lock_clear; then
    _cw_keep_check_lock=true
  fi
  _cw_keep_check_issued_valid=false
  if cw_assert_issued_copy 1; then
    _cw_keep_check_issued_valid=true
  fi
  _cw_keep_check_cert=false
  if cw_wait_cert alpha.certwarden.test \
    "$CW_E2E_TMP/$_cw_keep_check_name.pem"; then
    _cw_keep_check_cert=true
  fi
  cw_state_snapshot "$_cw_keep_check_name-after" || return 1
  _cw_keep_check_after=$CW_E2E_RUN_DIR/persistence/$_cw_keep_check_name-after.json
  _cw_keep_check_before_fp=$(cw_snapshot_field \
    "$_cw_keep_check_before" .serving_sha256)
  _cw_keep_check_after_fp=$(cw_snapshot_field \
    "$_cw_keep_check_after" .serving_sha256)
  _cw_keep_check_fp_same=false
  if [ -n "$_cw_keep_check_before_fp" ] &&
    [ "$_cw_keep_check_before_fp" = "$_cw_keep_check_after_fp" ]; then
    _cw_keep_check_fp_same=true
  fi
  _cw_keep_check_before_issued=$(cw_snapshot_field \
    "$_cw_keep_check_before" .issued_recorded_at)
  _cw_keep_check_after_issued=$(cw_snapshot_field \
    "$_cw_keep_check_after" .issued_recorded_at)
  _cw_keep_check_issued_same=false
  if [ -n "$_cw_keep_check_before_issued" ] &&
    [ "$_cw_keep_check_before_issued" = "$_cw_keep_check_after_issued" ]; then
    _cw_keep_check_issued_same=true
  fi
  _cw_keep_check_before_update=$(cw_snapshot_field \
    "$_cw_keep_check_before" .ssl_update_time)
  _cw_keep_check_after_update=$(cw_snapshot_field \
    "$_cw_keep_check_after" .ssl_update_time)
  _cw_keep_check_update_same=false
  if [ -n "$_cw_keep_check_before_update" ] &&
    [ "$_cw_keep_check_before_update" != 0 ] &&
    [ "$_cw_keep_check_before_update" = "$_cw_keep_check_after_update" ]; then
    _cw_keep_check_update_same=true
  fi
  _cw_keep_check_preserved=false
  if cw_assert_snapshot_preserved \
    "$_cw_keep_check_before" "$_cw_keep_check_after"; then
    _cw_keep_check_preserved=true
  fi
  cw_record_issued 1 || true
  cw_record_lock || true
  _cw_keep_check_result=failure
  if [ "$_cw_keep_check_rc" -eq 0 ] &&
    [ "$_cw_keep_check_acme" = false ] &&
    [ "$_cw_keep_check_lock" = true ] &&
    [ "$_cw_keep_check_issued_valid" = true ] &&
    [ "$_cw_keep_check_cert" = true ] &&
    [ "$_cw_keep_check_preserved" = true ]; then
    _cw_keep_check_result=success
  fi
  jq -n \
    --arg name "$_cw_keep_check_name" \
    --arg result "$_cw_keep_check_result" \
    --argjson cycle_rc "$_cw_keep_check_rc" \
    --argjson acme_invoked "$_cw_keep_check_acme" \
    --argjson lock_clear "$_cw_keep_check_lock" \
    --argjson issued_copy_valid "$_cw_keep_check_issued_valid" \
    --argjson serving_certificate "$_cw_keep_check_cert" \
    --argjson fingerprint_unchanged "$_cw_keep_check_fp_same" \
    --argjson issued_recorded_at_unchanged "$_cw_keep_check_issued_same" \
    --argjson ssl_update_time_unchanged "$_cw_keep_check_update_same" \
    '{
      name: $name,
      result: $result,
      cycle_rc: $cycle_rc,
      acme_invoked: $acme_invoked,
      lock_clear: $lock_clear,
      issued_copy_valid: $issued_copy_valid,
      serving_certificate: $serving_certificate,
      fingerprint_unchanged: $fingerprint_unchanged,
      issued_recorded_at_unchanged: $issued_recorded_at_unchanged,
      ssl_update_time_unchanged: $ssl_update_time_unchanged
    }' > "$CW_E2E_RUN_DIR/persistence/$_cw_keep_check_name-result.json"
  [ "$_cw_keep_check_result" = success ]
}

cw_feature_keep() {
  cw_ensure_serving || return 1
  cw_state_snapshot keep-before || return 1
  cw_run_keep_check keep keep-before
}

cw_feature_restart_process() {
  cw_ensure_serving || return 1
  cw_state_snapshot process-before || return 1
  _cw_process_before=$CW_E2E_RUN_DIR/persistence/process-before.json
  _cw_process_before_etcd=$(cw_snapshot_field "$_cw_process_before" \
    .etcd_container)
  _cw_process_before_apisix=$(cw_snapshot_field "$_cw_process_before" \
    .apisix_container)
  _cw_process_before_volumes=$(cw_project_volumes)
  _cw_process_log=$CW_E2E_RUN_DIR/persistence/process-restart.log
  : > "$_cw_process_log"
  _cw_process_rc=0
  cw_compose restart etcd >> "$_cw_process_log" 2>&1 || _cw_process_rc=$?
  cat "$_cw_process_log"
  if [ "$_cw_process_rc" -eq 0 ]; then
    cw_wait_for etcd cw_check_etcd || _cw_process_rc=$?
  fi
  if [ "$_cw_process_rc" -eq 0 ]; then
    cw_compose restart apisix >> "$_cw_process_log" 2>&1 ||
      _cw_process_rc=$?
    cat "$_cw_process_log"
  fi
  if [ "$_cw_process_rc" -eq 0 ]; then
    cw_wait_for APISIX cw_check_apisix || _cw_process_rc=$?
  fi
  if [ "$_cw_process_rc" -ne 0 ]; then
    return "$_cw_process_rc"
  fi
  cw_wait_cert alpha.certwarden.test "$CW_E2E_TMP/process-restart.pem" ||
    return 1
  cw_state_snapshot process-after || return 1
  _cw_process_after=$CW_E2E_RUN_DIR/persistence/process-after.json
  _cw_process_after_etcd=$(cw_snapshot_field "$_cw_process_after" \
    .etcd_container)
  _cw_process_after_apisix=$(cw_snapshot_field "$_cw_process_after" \
    .apisix_container)
  _cw_process_after_volumes=$(cw_project_volumes)
  _cw_process_ids_same=false
  if [ -n "$_cw_process_before_etcd" ] &&
    [ "$_cw_process_before_etcd" = "$_cw_process_after_etcd" ] &&
    [ -n "$_cw_process_before_apisix" ] &&
    [ "$_cw_process_before_apisix" = "$_cw_process_after_apisix" ]; then
    _cw_process_ids_same=true
  fi
  _cw_process_volumes_same=false
  if [ -n "$_cw_process_before_volumes" ] &&
    [ "$_cw_process_before_volumes" = "$_cw_process_after_volumes" ]; then
    _cw_process_volumes_same=true
  fi
  _cw_process_preserved=false
  if cw_assert_snapshot_preserved \
    "$_cw_process_before" "$_cw_process_after"; then
    _cw_process_preserved=true
  fi
  _cw_process_keep_rc=0
  cw_run_keep_check keep-after-process-restart "$_cw_process_after" ||
    _cw_process_keep_rc=$?
  _cw_process_result=failure
  if [ "$_cw_process_ids_same" = true ] &&
    [ "$_cw_process_volumes_same" = true ] &&
    [ "$_cw_process_preserved" = true ] &&
    [ "$_cw_process_keep_rc" -eq 0 ]; then
    _cw_process_result=success
  fi
  jq -n \
    --arg result "$_cw_process_result" \
    --argjson restart_rc "$_cw_process_rc" \
    --argjson container_ids_unchanged "$_cw_process_ids_same" \
    --argjson volumes_preserved "$_cw_process_volumes_same" \
    --argjson state_preserved "$_cw_process_preserved" \
    --argjson keep_cycle_rc "$_cw_process_keep_rc" \
    '{
      name: "restart-process",
      result: $result,
      restart_rc: $restart_rc,
      container_ids_unchanged: $container_ids_unchanged,
      volumes_preserved: $volumes_preserved,
      state_preserved: $state_preserved,
      keep_cycle_rc: $keep_cycle_rc
    }' > "$CW_E2E_RUN_DIR/persistence/restart-process-result.json"
  [ "$_cw_process_result" = success ]
}

cw_feature_recreate_preserve() {
  cw_ensure_serving || return 1
  cw_state_snapshot recreate-before || return 1
  _cw_recreate_before=$CW_E2E_RUN_DIR/persistence/recreate-before.json
  _cw_recreate_before_etcd=$(cw_snapshot_field "$_cw_recreate_before" \
    .etcd_container)
  _cw_recreate_before_apisix=$(cw_snapshot_field \
    "$_cw_recreate_before" .apisix_container)
  _cw_recreate_before_volumes=$(cw_project_volumes)
  _cw_recreate_log=$CW_E2E_RUN_DIR/persistence/recreate-preserve.log
  : > "$_cw_recreate_log"
  _cw_recreate_rc=0
  cw_compose up -d --force-recreate etcd \
    >> "$_cw_recreate_log" 2>&1 || _cw_recreate_rc=$?
  cat "$_cw_recreate_log"
  if [ "$_cw_recreate_rc" -eq 0 ]; then
    cw_wait_for etcd cw_check_etcd || _cw_recreate_rc=$?
  fi
  if [ "$_cw_recreate_rc" -eq 0 ]; then
    cw_compose up -d --force-recreate apisix \
      >> "$_cw_recreate_log" 2>&1 || _cw_recreate_rc=$?
    cat "$_cw_recreate_log"
  fi
  if [ "$_cw_recreate_rc" -eq 0 ]; then
    cw_wait_for APISIX cw_check_apisix || _cw_recreate_rc=$?
  fi
  if [ "$_cw_recreate_rc" -ne 0 ]; then
    return "$_cw_recreate_rc"
  fi
  cw_wait_cert alpha.certwarden.test "$CW_E2E_TMP/recreate-preserve.pem" ||
    return 1
  cw_state_snapshot recreate-after || return 1
  _cw_recreate_after=$CW_E2E_RUN_DIR/persistence/recreate-after.json
  _cw_recreate_after_etcd=$(cw_snapshot_field "$_cw_recreate_after" \
    .etcd_container)
  _cw_recreate_after_apisix=$(cw_snapshot_field \
    "$_cw_recreate_after" .apisix_container)
  _cw_recreate_after_volumes=$(cw_project_volumes)
  _cw_recreate_ids_changed=false
  if [ -n "$_cw_recreate_before_etcd" ] &&
    [ -n "$_cw_recreate_after_etcd" ] &&
    [ "$_cw_recreate_before_etcd" != "$_cw_recreate_after_etcd" ] &&
    [ -n "$_cw_recreate_before_apisix" ] &&
    [ -n "$_cw_recreate_after_apisix" ] &&
    [ "$_cw_recreate_before_apisix" != "$_cw_recreate_after_apisix" ]; then
    _cw_recreate_ids_changed=true
  fi
  _cw_recreate_volumes_same=false
  if [ -n "$_cw_recreate_before_volumes" ] &&
    [ "$_cw_recreate_before_volumes" = "$_cw_recreate_after_volumes" ]; then
    _cw_recreate_volumes_same=true
  fi
  _cw_recreate_preserved=false
  if cw_assert_snapshot_preserved \
    "$_cw_recreate_before" "$_cw_recreate_after"; then
    _cw_recreate_preserved=true
  fi
  _cw_recreate_keep_rc=0
  cw_run_keep_check keep-after-recreate-preserve \
    "$_cw_recreate_after" || _cw_recreate_keep_rc=$?
  _cw_recreate_result=failure
  if [ "$_cw_recreate_ids_changed" = true ] &&
    [ "$_cw_recreate_volumes_same" = true ] &&
    [ "$_cw_recreate_preserved" = true ] &&
    [ "$_cw_recreate_keep_rc" -eq 0 ]; then
    _cw_recreate_result=success
  fi
  jq -n \
    --arg result "$_cw_recreate_result" \
    --argjson recreate_rc "$_cw_recreate_rc" \
    --argjson container_ids_changed "$_cw_recreate_ids_changed" \
    --argjson volumes_preserved "$_cw_recreate_volumes_same" \
    --argjson state_preserved "$_cw_recreate_preserved" \
    --argjson keep_cycle_rc "$_cw_recreate_keep_rc" \
    '{
      name: "recreate-preserve",
      result: $result,
      recreate_rc: $recreate_rc,
      container_ids_changed: $container_ids_changed,
      volumes_preserved: $volumes_preserved,
      state_preserved: $state_preserved,
      keep_cycle_rc: $keep_cycle_rc
    }' > "$CW_E2E_RUN_DIR/persistence/recreate-preserve-result.json"
  [ "$_cw_recreate_result" = success ]
}

cw_feature_reinit_volumes() {
  cw_ensure_serving || return 1
  cw_state_snapshot reinit-before || return 1
  _cw_reinit_before=$CW_E2E_RUN_DIR/persistence/reinit-before.json
  _cw_reinit_before_issued=$(cw_snapshot_field \
    "$_cw_reinit_before" .issued_recorded_at)
  _cw_reinit_down_log=$CW_E2E_RUN_DIR/persistence/reinit-down.log
  _cw_reinit_down_rc=0
  cw_compose down -v --remove-orphans \
    > "$_cw_reinit_down_log" 2>&1 || _cw_reinit_down_rc=$?
  cat "$_cw_reinit_down_log"
  if [ "$_cw_reinit_down_rc" -ne 0 ]; then
    return "$_cw_reinit_down_rc"
  fi
  _cw_reinit_containers=$(cw_project_containers)
  _cw_reinit_volumes=$(cw_project_volumes)
  _cw_reinit_removed=false
  if [ -z "$_cw_reinit_containers" ] && [ -z "$_cw_reinit_volumes" ]; then
    _cw_reinit_removed=true
  fi
  _cw_reinit_up_log=$CW_E2E_RUN_DIR/persistence/reinit-up.log
  _cw_reinit_up_rc=0
  cw_up_start > "$_cw_reinit_up_log" 2>&1 || _cw_reinit_up_rc=$?
  cat "$_cw_reinit_up_log"
  if [ "$_cw_reinit_up_rc" -ne 0 ]; then
    return "$_cw_reinit_up_rc"
  fi
  _cw_reinit_ssl_absent=false
  if ! cw_admin_request "$CW_E2E_ADMIN_KEY" \
    /apisix/admin/ssls/1 > /dev/null 2>&1; then
    _cw_reinit_ssl_absent=true
  fi
  _cw_reinit_issued_absent=false
  if [ -z "$(cw_etcdctl get \
    /certwarden/issued/1 --print-value-only 2> /dev/null || true)" ]; then
    _cw_reinit_issued_absent=true
  fi
  _cw_reinit_wait=0
  while [ "$(date +%s)" -le "${_cw_reinit_before_issued:-0}" ]; do
    _cw_reinit_wait=$((_cw_reinit_wait + 1))
    if [ "$_cw_reinit_wait" -gt 10 ]; then
      cw_fail "clock did not advance past the old issuance"
      return 1
    fi
    sleep 1
  done
  _cw_reinit_cycle_rc=0
  cw_run_cycle reinit-cycle || _cw_reinit_cycle_rc=$?
  _cw_reinit_cert=false
  if [ "$_cw_reinit_cycle_rc" -eq 0 ] &&
    cw_assert_no_cloudflare "$CW_E2E_RUN_DIR/cycles/reinit-cycle.log" &&
    cw_wait_cert alpha.certwarden.test "$CW_E2E_TMP/reinit-first.pem" &&
    cw_assert_domains "$CW_E2E_TMP/reinit-first.pem" \
      alpha.certwarden.test beta.certwarden.test &&
    cw_assert_p384 "$CW_E2E_TMP/reinit-first.pem" &&
    cw_assert_short_lived "$CW_E2E_TMP/reinit-first.pem"; then
    _cw_reinit_cert=true
    cw_record_cert reinit-first "$CW_E2E_TMP/reinit-first.pem" || true
  fi
  _cw_reinit_issued_valid=false
  if cw_assert_issued_copy 1; then
    _cw_reinit_issued_valid=true
  fi
  cw_record_issued 1 || true
  _cw_reinit_lock=false
  if cw_assert_lock_clear; then
    _cw_reinit_lock=true
  fi
  cw_record_lock || true
  cw_state_snapshot reinit-after || return 1
  _cw_reinit_after=$CW_E2E_RUN_DIR/persistence/reinit-after.json
  _cw_reinit_fresh=false
  if cw_assert_snapshot_reinitialized \
    "$_cw_reinit_before" "$_cw_reinit_after"; then
    _cw_reinit_fresh=true
  fi
  _cw_reinit_result=failure
  if [ "$_cw_reinit_removed" = true ] &&
    [ "$_cw_reinit_ssl_absent" = true ] &&
    [ "$_cw_reinit_issued_absent" = true ] &&
    [ "$_cw_reinit_cycle_rc" -eq 0 ] &&
    [ "$_cw_reinit_cert" = true ] &&
    [ "$_cw_reinit_issued_valid" = true ] &&
    [ "$_cw_reinit_lock" = true ] &&
    [ "$_cw_reinit_fresh" = true ]; then
    _cw_reinit_result=success
  fi
  jq -n \
    --arg result "$_cw_reinit_result" \
    --argjson down_rc "$_cw_reinit_down_rc" \
    --argjson up_rc "$_cw_reinit_up_rc" \
    --argjson resources_removed "$_cw_reinit_removed" \
    --argjson ssl_absent_before_cycle "$_cw_reinit_ssl_absent" \
    --argjson issued_absent_before_cycle "$_cw_reinit_issued_absent" \
    --argjson cycle_rc "$_cw_reinit_cycle_rc" \
    --argjson new_certificate "$_cw_reinit_cert" \
    --argjson issued_copy_valid "$_cw_reinit_issued_valid" \
    --argjson lock_clear "$_cw_reinit_lock" \
    --argjson fresh_issuance "$_cw_reinit_fresh" \
    '{
      name: "reinit-volumes",
      result: $result,
      down_rc: $down_rc,
      up_rc: $up_rc,
      resources_removed: $resources_removed,
      ssl_absent_before_cycle: $ssl_absent_before_cycle,
      issued_absent_before_cycle: $issued_absent_before_cycle,
      cycle_rc: $cycle_rc,
      new_certificate: $new_certificate,
      issued_copy_valid: $issued_copy_valid,
      lock_clear: $lock_clear,
      fresh_issuance: $fresh_issuance
    }' > "$CW_E2E_RUN_DIR/persistence/reinit-volumes-result.json"
  [ "$_cw_reinit_result" = success ]
}

cw_drive_one() {
  _cw_drive_one_name=$1
  _cw_drive_one_fn=$2
  _cw_drive_one_started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_drive_one_started_epoch=$(date +%s)
  _cw_drive_one_rc=0
  "$_cw_drive_one_fn" || _cw_drive_one_rc=$?
  cw_record_feature "$_cw_drive_one_name" "$_cw_drive_one_rc" \
    "$_cw_drive_one_started" \
    "${CW_E2E_FEATURE_TIMEOUT_SECONDS:-900}" \
    "$_cw_drive_one_started_epoch"
  return "$_cw_drive_one_rc"
}

cw_feature_all() {
  cw_drive_one issuance cw_feature_issuance || return 1
  cw_drive_one renewal cw_feature_renewal || return 1
  cw_drive_one keep cw_feature_keep || return 1
  cw_drive_one restart-process cw_feature_restart_process || return 1
  cw_drive_one recreate-preserve cw_feature_recreate_preserve || return 1
  cw_drive_one reinit-volumes cw_feature_reinit_volumes || return 1
  cw_drive_one recovery cw_feature_recovery || return 1
}

cw_cmd_drive() {
  if ! cw_run_open; then
    cw_fail "no staged run; call up first"
    return 1
  fi
  if [ "${CW_E2E_STARTED:-0}" != 1 ]; then
    cw_fail "run $CW_E2E_RUN_ID is not up"
    return 1
  fi
  if [ "$#" -eq 0 ]; then
    set -- all
  fi
  _cw_drive_rc=0
  for _cw_drive_feature in "$@"; do
    case $_cw_drive_feature in
      all)
        cw_drive_one all cw_feature_all || _cw_drive_rc=$?
        ;;
      issuance | first-issuance | initial-issuance)
        cw_drive_one "$_cw_drive_feature" cw_feature_issuance ||
          _cw_drive_rc=$?
        ;;
      renewal)
        cw_drive_one "$_cw_drive_feature" cw_feature_renewal ||
          _cw_drive_rc=$?
        ;;
      recovery | deploy-recovery)
        cw_drive_one "$_cw_drive_feature" cw_feature_recovery ||
          _cw_drive_rc=$?
        ;;
      keep | keep-noop)
        cw_drive_one "$_cw_drive_feature" cw_feature_keep ||
          _cw_drive_rc=$?
        ;;
      restart-process | process-restart)
        cw_drive_one "$_cw_drive_feature" cw_feature_restart_process ||
          _cw_drive_rc=$?
        ;;
      recreate-preserve | recreate | volume-preserve)
        cw_drive_one "$_cw_drive_feature" cw_feature_recreate_preserve ||
          _cw_drive_rc=$?
        ;;
      reinit-volumes | reinit | volume-reinit)
        cw_drive_one "$_cw_drive_feature" cw_feature_reinit_volumes ||
          _cw_drive_rc=$?
        ;;
      *)
        cw_fail "unknown feature $_cw_drive_feature"
        _cw_drive_rc=2
        ;;
    esac
    if [ "$_cw_drive_rc" -ne 0 ]; then
      break
    fi
    cw_cmd_collect || true
  done
  cw_manifest_write "$_cw_drive_rc" drive || true
  return "$_cw_drive_rc"
}

cw_cmd_collect() {
  if ! cw_run_open; then
    cw_fail "no run to collect"
    return 1
  fi
  mkdir -p "$CW_E2E_RUN_DIR/certificates" "$CW_E2E_RUN_DIR/issued" \
    "$CW_E2E_RUN_DIR/locks" "$CW_E2E_RUN_DIR/apisix" \
    "$CW_E2E_RUN_DIR/etcd" "$CW_E2E_RUN_DIR/logs"
  if [ -n "${CW_E2E_TMP:-}" ]; then
    mkdir -p "$CW_E2E_TMP"
  fi
  if [ ! -f "$CW_E2E_RUN_DIR/doctor/doctor.rc" ]; then
    cw_doctor || true
  fi
  for _cw_collect_sni in \
    alpha.certwarden.test \
    beta.certwarden.test \
    recovery.certwarden.test; do
    _cw_collect_name=serving-${_cw_collect_sni%%.*}
    if cw_fetch_cert "$_cw_collect_sni" \
      "$CW_E2E_TMP/$_cw_collect_name.pem" &&
      [ -s "$CW_E2E_TMP/$_cw_collect_name.pem" ]; then
      cw_record_cert "$_cw_collect_name" \
        "$CW_E2E_TMP/$_cw_collect_name.pem" || true
    fi
  done
  if cw_check_etcd; then
    _cw_collect_keys=$(cw_etcdctl get --prefix /certwarden/issued \
      --keys-only 2> /dev/null || true)
    for _cw_collect_key in $_cw_collect_keys; do
      _cw_collect_id=${_cw_collect_key##*/}
      [ -n "$_cw_collect_id" ] || continue
      cw_record_issued "$_cw_collect_id" || true
    done
    cw_record_lock || true
    cw_record_etcd || true
    cw_record_apisix 1 || true
    cw_record_apisix 2 || true
  fi
  cw_collect_logs || true
  cw_manifest_write 0 collect || true
  return 0
}

cw_cmd_doctor() {
  if ! cw_run_open; then
    cw_fail "no run to inspect"
    return 1
  fi
  _cw_doctor_rc=0
  cw_doctor || _cw_doctor_rc=$?
  cw_manifest_write "$_cw_doctor_rc" doctor || true
  return "$_cw_doctor_rc"
}

cw_cmd_down() {
  if ! cw_run_open; then
    cw_log "no run state; nothing to remove"
    return 0
  fi
  mkdir -p "$CW_E2E_RUN_DIR/down"
  _cw_down_rc=0
  if [ "${CW_E2E_OWNED:-0}" = 1 ] && [ "${CW_E2E_STARTED:-0}" = 1 ]; then
    cw_compose down -v --remove-orphans \
      > "$CW_E2E_RUN_DIR/down/down.log" 2>&1 || _cw_down_rc=$?
  elif [ "${CW_E2E_OWNED:-0}" = 1 ]; then
    printf 'compose project %s is already down; skipped\n' \
      "$CW_E2E_PROJECT" > "$CW_E2E_RUN_DIR/down/down.log"
  else
    printf 'run does not own compose project %s; skipped\n' \
      "$CW_E2E_PROJECT" > "$CW_E2E_RUN_DIR/down/down.log"
  fi
  printf '%s\n' "$_cw_down_rc" > "$CW_E2E_RUN_DIR/down/down.rc"
  printf '%s\n' "$_cw_down_rc" > "$CW_E2E_RUN_DIR/down.exit"
  if [ "$_cw_down_rc" -eq 0 ]; then
    CW_E2E_OWNED=0
    CW_E2E_STARTED=0
    export CW_E2E_OWNED CW_E2E_STARTED
    cw_state_write
    cw_state_index_clear
    case ${CW_E2E_TMP:-} in
      "${TMPDIR:-/tmp}"/certwarden-e2e-*) rm -rf "$CW_E2E_TMP" ;;
    esac
  fi
  jq -n --argjson rc "$_cw_down_rc" \
    --arg project "$CW_E2E_PROJECT" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{rc: $rc, project: $project, finished_at: $finished_at}' \
    > "$CW_E2E_RUN_DIR/down/result.json"
  cw_manifest_write "$_cw_down_rc" down || true
  return "$_cw_down_rc"
}

cw_all_exit() {
  _cw_all_status=$?
  trap - EXIT INT TERM
  # An all run must never collect, clean, or rewrite a run it did not start.
  if [ "${CW_E2E_ALL_ACTIVE:-0}" = 1 ] &&
    [ "${CW_E2E_ALL_OWNS:-0}" != 1 ]; then
    exit "$_cw_all_status"
  fi
  _cw_all_down_rc=0
  cw_cmd_down || _cw_all_down_rc=$?
  if [ "$_cw_all_status" -eq 0 ] && [ "$_cw_all_down_rc" -ne 0 ]; then
    _cw_all_status=$_cw_all_down_rc
  fi
  if [ "$_cw_all_status" -ne 0 ]; then
    cw_compose logs --no-color 2> /dev/null || true
  fi
  cw_manifest_write "$_cw_all_status" "${CW_E2E_ALL_COMMAND:-all}" || true
  exit "$_cw_all_status"
}

cw_cmd_all() {
  CW_E2E_ALL_ACTIVE=1
  CW_E2E_ALL_OWNS=0
  export CW_E2E_ALL_ACTIVE CW_E2E_ALL_OWNS
  _cw_all_status=0
  trap cw_all_exit EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  cw_cmd_up --new || _cw_all_status=$?
  if [ "$_cw_all_status" -eq 0 ]; then
    cw_doctor || _cw_all_status=$?
  fi
  if [ "$_cw_all_status" -eq 0 ]; then
    cw_cmd_drive all || _cw_all_status=$?
  fi
  if [ "${CW_E2E_ALL_OWNS:-0}" = 1 ]; then
    cw_cmd_collect || true
  fi
  if [ "$_cw_all_status" -eq 0 ]; then
    printf '%s\n' 'e2e ok'
  fi
  exit "$_cw_all_status"
}
