#!/bin/sh
# Single-Node E2E harness stages and evidence helpers.
# Sourced by run.sh. This file only defines functions and defaults.

CW_E2E_ROOT=${CW_E2E_ROOT:-$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)}
CW_E2E_DIR=${CW_E2E_DIR:-$CW_E2E_ROOT/tests/e2e}
CW_E2E_EVIDENCE_ROOT=${CW_E2E_EVIDENCE_ROOT:-$CW_E2E_ROOT/.e2e-evidence}
CW_E2E_STATE_DIR=${CW_E2E_STATE_DIR:-$CW_E2E_EVIDENCE_ROOT/state}
CW_E2E_LOCK_DIR=${CW_E2E_LOCK_DIR:-$CW_E2E_EVIDENCE_ROOT/.locks}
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

cw_state_env_value() {
  _cw_state_env_file=$1
  _cw_state_env_key=$2
  [ -f "$_cw_state_env_file" ] || return 0
  sed -n "s/^${_cw_state_env_key}='\\([^']*\\)'\$/\\1/p" \
    "$_cw_state_env_file" 2> /dev/null | tail -n 1
}

cw_state_index_write() {
  mkdir -p "$CW_E2E_STATE_DIR" || return 1
  {
    printf 'run_id=%s\n' "$CW_E2E_RUN_ID"
    printf 'project=%s\n' "$CW_E2E_PROJECT"
    printf 'evidence_dir=%s\n' "$CW_E2E_RUN_DIR"
    printf 'generation=%s\n' "${CW_E2E_RUN_GENERATION:-}"
    printf 'owned=%s\n' "${CW_E2E_OWNED:-0}"
    printf 'started=%s\n' "${CW_E2E_STARTED:-0}"
  } > "$CW_E2E_STATE_DIR/current.tmp" || {
    rm -f "$CW_E2E_STATE_DIR/current.tmp"
    return 1
  }
  if ! mv "$CW_E2E_STATE_DIR/current.tmp" \
    "$CW_E2E_STATE_DIR/current"; then
    rm -f "$CW_E2E_STATE_DIR/current.tmp"
    cw_fail "could not update the shared run index"
    return 1
  fi
}

cw_state_index_clear() {
  [ -f "$CW_E2E_STATE_DIR/current" ] || return 0
  _cw_clear_dir=$(sed -n 's/^evidence_dir=//p' \
    "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
  _cw_clear_gen=$(sed -n 's/^generation=//p' \
    "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
  if [ -n "${CW_E2E_RUN_DIR:-}" ] && [ -n "$_cw_clear_dir" ] &&
    [ "$_cw_clear_dir" != "$CW_E2E_RUN_DIR" ]; then
    return 0
  fi
  if [ -n "${CW_E2E_RUN_GENERATION:-}" ] && [ -n "$_cw_clear_gen" ] &&
    [ "$_cw_clear_gen" != "$CW_E2E_RUN_GENERATION" ]; then
    return 0
  fi
  rm -f "$CW_E2E_STATE_DIR/current"
}

cw_new_generation() {
  _cw_generation=$(od -An -N8 -tx1 /dev/urandom 2> /dev/null |
    tr -d ' \n' || true)
  if [ -z "$_cw_generation" ]; then
    _cw_generation="$(date +%s)-$$"
  fi
  printf '%s\n' "$_cw_generation"
}

cw_manager_lock_acquire() {
  _cw_lock_depth=${CW_E2E_MANAGER_LOCK_DEPTH:-0}
  case $_cw_lock_depth in
    '' | *[!0-9]*) _cw_lock_depth=0 ;;
  esac
  if [ "$_cw_lock_depth" -gt 0 ]; then
    CW_E2E_MANAGER_LOCK_DEPTH=$((_cw_lock_depth + 1))
    export CW_E2E_MANAGER_LOCK_DEPTH
    return 0
  fi
  if ! command -v flock > /dev/null 2>&1; then
    cw_fail "flock is required to coordinate E2E run ownership"
    return 1
  fi
  mkdir -p "$CW_E2E_LOCK_DIR" || return 1
  exec 7> "$CW_E2E_LOCK_DIR/manager.lock" || return 1
  if ! flock -x -w "${CW_E2E_LOCK_TIMEOUT:-60}" 7; then
    exec 7>&-
    cw_fail "timed out waiting for the E2E run state lock"
    return 1
  fi
  CW_E2E_MANAGER_LOCK_HELD=1
  CW_E2E_MANAGER_LOCK_DEPTH=1
  export CW_E2E_MANAGER_LOCK_HELD CW_E2E_MANAGER_LOCK_DEPTH
}

cw_manager_lock_release() {
  _cw_lock_depth=${CW_E2E_MANAGER_LOCK_DEPTH:-0}
  case $_cw_lock_depth in
    '' | *[!0-9]*) _cw_lock_depth=0 ;;
  esac
  if [ "$_cw_lock_depth" -le 0 ]; then
    return 0
  fi
  if [ "$_cw_lock_depth" -gt 1 ]; then
    CW_E2E_MANAGER_LOCK_DEPTH=$((_cw_lock_depth - 1))
    export CW_E2E_MANAGER_LOCK_DEPTH
    return 0
  fi
  flock -u 7 2> /dev/null || true
  exec 7>&-
  CW_E2E_MANAGER_LOCK_HELD=0
  CW_E2E_MANAGER_LOCK_DEPTH=0
  export CW_E2E_MANAGER_LOCK_HELD CW_E2E_MANAGER_LOCK_DEPTH
}

cw_run_dir_active() {
  _cw_run_dir_active=$1
  if [ -f "$_cw_run_dir_active/state/env" ]; then
    [ "$(cw_state_env_value "$_cw_run_dir_active/state/env" \
      CW_E2E_STARTED)" = 1 ]
    return $?
  fi
  if [ -f "$CW_E2E_STATE_DIR/current" ]; then
    _cw_active_index_dir=$(sed -n 's/^evidence_dir=//p' \
      "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
    if [ "$_cw_active_index_dir" = "$_cw_run_dir_active" ]; then
      _cw_active_index_owned=$(sed -n 's/^owned=//p' \
        "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
      _cw_active_index_started=$(sed -n 's/^started=//p' \
        "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
      if [ "$_cw_active_index_owned" = 1 ] ||
        [ "$_cw_active_index_started" = 1 ]; then
        return 0
      fi
    fi
  fi
  return 1
}

cw_active_run_dir() {
  _cw_active_candidate=
  if [ -f "$CW_E2E_STATE_DIR/current" ]; then
    _cw_active_candidate=$(sed -n 's/^evidence_dir=//p' \
      "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
  fi
  if [ -z "$_cw_active_candidate" ] && [ -n "${CW_E2E_RUN_POINTER:-}" ]; then
    if [ -f "$CW_E2E_RUN_POINTER" ]; then
      IFS= read -r _cw_active_candidate < "$CW_E2E_RUN_POINTER" ||
        _cw_active_candidate=
    fi
  fi
  if [ -n "$_cw_active_candidate" ] &&
    cw_run_dir_active "$_cw_active_candidate"; then
    printf '%s\n' "$_cw_active_candidate"
    return 0
  fi
  return 1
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
  mkdir -p "$CW_E2E_RUN_DIR/state" || return 1
  _cw_state_write_rc=0
  {
    printf 'CW_E2E_RUN_ID=%s\n' "$(cw_sh_quote "$CW_E2E_RUN_ID")"
    printf 'CW_E2E_PROJECT=%s\n' "$(cw_sh_quote "$CW_E2E_PROJECT")"
    printf 'CW_E2E_RUN_GENERATION=%s\n' \
      "$(cw_sh_quote "${CW_E2E_RUN_GENERATION:-}")"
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
      cw_state_write_extra || _cw_state_write_rc=$?
    fi
  } > "$CW_E2E_RUN_DIR/state/env.tmp" || _cw_state_write_rc=$?
  if [ "$_cw_state_write_rc" -ne 0 ] ||
    ! mv "$CW_E2E_RUN_DIR/state/env.tmp" "$CW_E2E_RUN_DIR/state/env"; then
    rm -f "$CW_E2E_RUN_DIR/state/env.tmp"
    cw_fail "could not persist run state"
    return 1
  fi
  if [ -n "${CW_E2E_RUN_ID:-}" ] && [ -n "${CW_E2E_PROJECT:-}" ] &&
    [ "${CW_E2E_SKIP_INDEX:-0}" != 1 ]; then
    cw_state_index_write || return 1
  fi
  return 0
}

cw_state_load() {
  _cw_state_file=$1/state/env
  [ -f "$_cw_state_file" ] || return 1
  # shellcheck disable=SC1090
  . "$_cw_state_file"
  cw_e2e_defaults
  export CW_E2E_RUN_ID CW_E2E_PROJECT CW_E2E_OWNED CW_E2E_STARTED CW_E2E_TMP
  export CW_E2E_RUN_GENERATION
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
  if [ -e "$CW_E2E_RUN_DIR" ]; then
    if [ ! -d "$CW_E2E_RUN_DIR" ] ||
      [ -n "$(ls -A "$CW_E2E_RUN_DIR" 2> /dev/null)" ]; then
      cw_fail "run directory already exists; use a new run ID or --new: $CW_E2E_RUN_DIR"
      return 1
    fi
  fi
  CW_E2E_CREATED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  CW_E2E_RUN_GENERATION=$(cw_new_generation)
  CW_E2E_OWNED=${CW_E2E_OWNED:-0}
  CW_E2E_STARTED=${CW_E2E_STARTED:-0}
  if [ -z "${CW_E2E_TMP:-}" ]; then
    CW_E2E_TMP=$(mktemp -d "${TMPDIR:-/tmp}/certwarden-e2e-$CW_E2E_RUN_ID.XXXXXX")
  fi
  export CW_E2E_RUN_ID CW_E2E_RUN_DIR CW_E2E_PROJECT CW_E2E_CREATED_AT
  export CW_E2E_RUN_GENERATION CW_E2E_OWNED CW_E2E_STARTED CW_E2E_TMP
  mkdir -p "$CW_E2E_RUN_DIR/state" "$CW_E2E_RUN_DIR/cycles" \
    "$CW_E2E_RUN_DIR/certificates" "$CW_E2E_RUN_DIR/issued" \
    "$CW_E2E_RUN_DIR/locks" "$CW_E2E_RUN_DIR/doctor" \
    "$CW_E2E_RUN_DIR/apisix" "$CW_E2E_RUN_DIR/etcd" \
    "$CW_E2E_RUN_DIR/logs" "$CW_E2E_RUN_DIR/down" \
    "$CW_E2E_RUN_DIR/up" "$CW_E2E_RUN_DIR/persistence"
  mkdir -p "$CW_E2E_EVIDENCE_ROOT" || return 1
  _cw_run_skip_prev=${CW_E2E_SKIP_INDEX+x}
  _cw_run_skip_old=${CW_E2E_SKIP_INDEX-}
  CW_E2E_SKIP_INDEX=1
  export CW_E2E_SKIP_INDEX
  _cw_run_state_rc=0
  cw_state_write || _cw_run_state_rc=$?
  if [ "$_cw_run_skip_prev" = x ]; then
    CW_E2E_SKIP_INDEX=$_cw_run_skip_old
    export CW_E2E_SKIP_INDEX
  else
    unset CW_E2E_SKIP_INDEX
  fi
  [ "$_cw_run_state_rc" -eq 0 ] || return "$_cw_run_state_rc"
  _cw_run_pointer=${CW_E2E_RUN_POINTER:-$CW_E2E_EVIDENCE_ROOT/current}
  printf '%s\n' "$CW_E2E_RUN_DIR" > "$_cw_run_pointer.tmp" || {
    rm -f "$_cw_run_pointer.tmp"
    return 1
  }
  if ! mv "$_cw_run_pointer.tmp" "$_cw_run_pointer"; then
    rm -f "$_cw_run_pointer.tmp"
    cw_fail "could not update the run pointer"
    return 1
  fi
  cw_state_index_write || return 1
  return 0
}

cw_run_open() {
  _cw_open_dir=$(cw_run_path) || return 1
  [ -d "$_cw_open_dir" ] || return 1
  CW_E2E_RUN_DIR=$_cw_open_dir
  export CW_E2E_RUN_DIR
  cw_state_load "$_cw_open_dir"
}

cw_project_containers() {
  _cw_project_containers_out=$(docker ps -a \
    --filter "label=com.docker.compose.project=$CW_E2E_PROJECT" \
    --format '{{.ID}} {{.Names}} {{.State}}' 2> /dev/null) || return 1
  printf '%s\n' "$_cw_project_containers_out" | sed '/^$/d'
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

cw_admin_delete_status() {
  _cw_admin_delete_key=$1
  _cw_admin_delete_path=$2
  _cw_admin_delete_code=$(curl --silent --show-error --max-time 5 \
    --request DELETE --header "X-API-KEY: $_cw_admin_delete_key" \
    --output /dev/null --write-out '%{http_code}' \
    "$(cw_admin_url "$_cw_admin_delete_path")" 2> /dev/null) ||
    _cw_admin_delete_code=000
  printf '%s\n' "$_cw_admin_delete_code"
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
  if command -v cw_cluster_check_etcd > /dev/null 2>&1; then
    cw_cluster_check_etcd
    return
  fi
  curl --silent --fail \
    "http://127.0.0.1:$CW_E2E_ETCD_PORT/health" > /dev/null 2>&1
}

cw_check_apisix() {
  if command -v cw_cluster_check_apisix > /dev/null 2>&1; then
    cw_cluster_check_apisix
    return
  fi
  _cw_apisix_code=$(cw_admin_status "$CW_E2E_ADMIN_KEY" /apisix/admin/ssls/1)
  [ "$_cw_apisix_code" = 200 ] || [ "$_cw_apisix_code" = 404 ]
}

cw_etcdctl() {
  if command -v cw_cluster_etcdctl > /dev/null 2>&1; then
    cw_cluster_etcdctl "$@"
    return
  fi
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
      cw_cert_covers_host "$_cw_wait_cert_out" "$_cw_wait_cert_sni"; then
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

cw_wait_cert_without() {
  _cw_wait_without_sni=$1
  _cw_wait_without_domain=$2
  _cw_wait_without_out=$3
  _cw_wait_without_i=0
  while :; do
    if cw_fetch_cert "$_cw_wait_without_sni" "$_cw_wait_without_out" &&
      [ -s "$_cw_wait_without_out" ] &&
      cw_cert_covers_host \
        "$_cw_wait_without_out" "$_cw_wait_without_sni" &&
      ! cw_cert_covers_host \
        "$_cw_wait_without_out" "$_cw_wait_without_domain"; then
      return 0
    fi
    _cw_wait_without_i=$((_cw_wait_without_i + 1))
    if [ "$_cw_wait_without_i" -gt 60 ]; then
      cw_fail "no serving Certificate for $_cw_wait_without_sni without $_cw_wait_without_domain"
      return 1
    fi
    sleep 1
  done
}

cw_fingerprint() {
  openssl x509 -in "$1" -noout -fingerprint -sha256 | sed 's/^.*=//'
}

# OpenSSL 3.0 prints a hostname mismatch but still exits 0 for -checkhost,
# so the diagnostic text is the portable source of truth.
cw_cert_covers_host() {
  _cw_cert_covers_file=$1
  _cw_cert_covers_host=$2
  _cw_cert_covers_out=$(LC_ALL=C openssl x509 \
    -in "$_cw_cert_covers_file" -noout \
    -checkhost "$_cw_cert_covers_host" 2>&1) || return 1
  printf '%s\n' "$_cw_cert_covers_out" |
    LC_ALL=C grep -Eq ' does match certificate[[:space:]]*$'
}

cw_assert_domains() {
  _cw_assert_cert=$1
  shift
  for _cw_assert_domain in "$@"; do
    cw_cert_covers_host "$_cw_assert_cert" "$_cw_assert_domain" || {
      cw_fail "Certificate does not cover $_cw_assert_domain"
      return 1
    }
  done
}

cw_assert_not_domain() {
  _cw_assert_not_cert=$1
  _cw_assert_not_domain=$2
  if cw_cert_covers_host "$_cw_assert_not_cert" \
    "$_cw_assert_not_domain"; then
    cw_fail "Certificate unexpectedly covers $_cw_assert_not_domain"
    return 1
  fi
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

cw_assert_issued_fingerprint() {
  _cw_issued_fp_file=$1
  _cw_issued_fp_expected=$2
  _cw_issued_fp_actual=$(jq -er '.fullchain_sha256 // empty' \
    "$_cw_issued_fp_file") || {
      cw_fail "issued copy fingerprint is unavailable"
      return 1
    }
  [ -n "$_cw_issued_fp_actual" ] &&
    [ "$_cw_issued_fp_actual" = "$_cw_issued_fp_expected" ] || {
      cw_fail "issued copy does not match the serving Certificate"
      return 1
    }
}

cw_assert_lock_clear() {
  _cw_lock_clear_value=$(cw_etcdctl get /locks/certwarden \
    --print-value-only 2> /dev/null) || {
      cw_fail "could not read the Cycle lock"
      return 1
    }
  [ -z "$_cw_lock_clear_value" ] || {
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

# shellcheck source=tests/e2e/lib/evidence.sh
. "$CW_E2E_DIR/lib/evidence.sh"
# shellcheck source=tests/e2e/lib/doctor.sh
. "$CW_E2E_DIR/lib/doctor.sh"
# shellcheck source=tests/e2e/lib/features.sh
. "$CW_E2E_DIR/lib/features.sh"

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
  if ! cw_sanitize_to "cycles/$_cw_cycle_name.log" "$_cw_cycle_log" \
    < "$_cw_cycle_tmp"; then
    [ "$_cw_cycle_rc" -ne 0 ] || _cw_cycle_rc=1
    rm -f "$_cw_cycle_log"
  fi
  printf '%s\n' "$_cw_cycle_rc" > "$CW_E2E_RUN_DIR/cycles/$_cw_cycle_name.rc"
  printf '%s\n' "$_cw_cycle_rc" > "$CW_E2E_RUN_DIR/cycles/$_cw_cycle_name.exit"
  if [ -f "$_cw_cycle_log" ]; then
    cat "$_cw_cycle_log"
  fi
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
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 \
    -e CERTWARDEN_ACME_ACCOUNT_EMAIL= \
    -e CERTWARDEN_ACME_SERVER= \
    -e CERTWARDEN_APISIX_ADMIN_KEY=e2e-viewer-key \
    "$@"
}

cw_assert_no_acme_log() {
  _cw_no_acme_log=$1
  if grep -Eq 'dns_cf|dns_challtestsrv|acme\.sh|CERTWARDEN_ACME_ACCOUNT_EMAIL|CERTWARDEN_ACME_SERVER' \
    "$_cw_no_acme_log" 2> /dev/null; then
    cw_fail "ACME was invoked during a keep Cycle"
    return 1
  fi
}

cw_log_has_acme_success() {
  grep -Eq 'Cert success\.' "$1"
}

cw_log_has_dns01_txt() {
  grep -q 'Adding TXT value:' "$1"
}

cw_assert_acme_dns01_log() {
  _cw_acme_dns01_log=$1
  [ -f "$_cw_acme_dns01_log" ] || {
    cw_fail "ACME Cycle log is missing"
    return 1
  }
  cw_log_has_acme_success "$_cw_acme_dns01_log" || {
    cw_fail "Cycle did not complete ACME issuance"
    return 1
  }
  cw_log_has_dns01_txt "$_cw_acme_dns01_log" || {
    cw_fail "Cycle did not use DNS-01"
    return 1
  }
}

cw_assert_ssl_snis() {
  _cw_assert_ssl_id=$1
  shift
  _cw_assert_ssl_json=$(cw_admin_request \
    "$CW_E2E_ADMIN_KEY" "/apisix/admin/ssls/$_cw_assert_ssl_id") || return 1
  _cw_assert_ssl_expected=$(printf '%s\n' "$@" |
    jq -R . | jq -s .)
  printf '%s' "$_cw_assert_ssl_json" | jq -e \
    --argjson expected "$_cw_assert_ssl_expected" \
    '.value.snis == $expected' > /dev/null || {
      cw_fail "SSL resource SNIs do not match: $*"
      return 1
    }
}

cw_up_start() {
  if command -v cw_cluster_up_start > /dev/null 2>&1; then
    cw_cluster_up_start
    return
  fi
  mkdir -p "$CW_E2E_RUN_DIR/up"
  _cw_up_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_up_rc=0
  _cw_up_foreign_rc=0
  _cw_up_foreign=$(cw_project_containers) || _cw_up_foreign_rc=$?
  if [ "$_cw_up_foreign_rc" -ne 0 ]; then
    cw_fail "could not inspect compose containers before up"
    _cw_up_rc=1
  elif [ -n "$_cw_up_foreign" ] && [ "${CW_E2E_OWNED:-0}" != 1 ]; then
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
    cw_state_write || _cw_up_rc=$?
    if [ "$_cw_up_rc" -eq 0 ]; then
      cw_compose build certwarden || _cw_up_rc=$?
    fi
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
  fi
  _cw_up_manifest_rc=0
  cw_manifest_write "$_cw_up_rc" up || _cw_up_manifest_rc=$?
  if [ "$_cw_up_rc" -eq 0 ] && [ "$_cw_up_manifest_rc" -ne 0 ]; then
    _cw_up_rc=$_cw_up_manifest_rc
  fi
  return "$_cw_up_rc"
}

cw_cmd_up() {
  cw_manager_lock_acquire || return 1
  _cw_cmd_up_outer_rc=0
  cw_cmd_up_locked "$@" || _cw_cmd_up_outer_rc=$?
  cw_manager_lock_release
  return "$_cw_cmd_up_outer_rc"
}

cw_cmd_up_locked() {
  _cw_up_mode=${1:-}
  _cw_up_target_dir=
  if [ -n "${CW_E2E_RUN_DIR:-}" ]; then
    _cw_up_target_dir=$CW_E2E_RUN_DIR
  elif [ -n "${CW_E2E_RUN_ID:-}" ]; then
    _cw_up_target_dir=$CW_E2E_EVIDENCE_ROOT/$CW_E2E_RUN_ID
  fi
  _cw_up_explicit=0
  [ -z "$_cw_up_target_dir" ] || _cw_up_explicit=1
  _cw_up_env_snapshot=$(mktemp "${TMPDIR:-/tmp}/certwarden-e2e-env.XXXXXX")
  cw_env_snapshot "$_cw_up_env_snapshot"
  _cw_up_active_dir=$(cw_active_run_dir || true)
  if [ "$_cw_up_mode" = --new ]; then
    if [ -n "$_cw_up_active_dir" ]; then
      rm -f "$_cw_up_env_snapshot"
      cw_fail "run $_cw_up_active_dir is active; run down first"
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
    CW_E2E_RUN_GENERATION=
    export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT CW_E2E_TMP
    export CW_E2E_RUN_GENERATION CW_E2E_OWNED CW_E2E_STARTED
    cw_run_new || return 1
  elif [ "$_cw_up_explicit" = 1 ]; then
    if [ -n "$_cw_up_active_dir" ]; then
      _cw_up_norm_target=$(CDPATH='' cd -- "$_cw_up_target_dir" 2> /dev/null &&
        pwd -P || printf '%s' "$_cw_up_target_dir")
      _cw_up_norm_active=$(CDPATH='' cd -- "$_cw_up_active_dir" 2> /dev/null &&
        pwd -P || printf '%s' "$_cw_up_active_dir")
      if [ "$_cw_up_norm_target" != "$_cw_up_norm_active" ]; then
        rm -f "$_cw_up_env_snapshot"
        cw_fail "run $_cw_up_active_dir is active; run down first"
        return 1
      fi
      cw_env_restore "$_cw_up_env_snapshot"
      rm -f "$_cw_up_env_snapshot"
      CW_E2E_RUN_DIR=$_cw_up_active_dir
      export CW_E2E_RUN_DIR
      cw_run_open || return 1
    else
      cw_env_restore "$_cw_up_env_snapshot"
      rm -f "$_cw_up_env_snapshot"
      cw_run_new || return 1
    fi
  elif [ -n "$_cw_up_active_dir" ]; then
    cw_env_restore "$_cw_up_env_snapshot"
    rm -f "$_cw_up_env_snapshot"
    CW_E2E_RUN_DIR=$_cw_up_active_dir
    export CW_E2E_RUN_DIR
    cw_run_open || return 1
  else
    cw_env_restore "$_cw_up_env_snapshot"
    rm -f "$_cw_up_env_snapshot"
    CW_E2E_RUN_DIR=
    CW_E2E_RUN_ID=
    CW_E2E_PROJECT=
    CW_E2E_TMP=
    CW_E2E_OWNED=0
    CW_E2E_STARTED=0
    CW_E2E_RUN_GENERATION=
    export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT CW_E2E_TMP
    export CW_E2E_RUN_GENERATION CW_E2E_OWNED CW_E2E_STARTED
    cw_run_new || return 1
  fi
  mkdir -p "${CW_E2E_TMP:-${TMPDIR:-/tmp}}"
  _cw_up_log_tmp=${CW_E2E_TMP:-${TMPDIR:-/tmp}}/up.log
  _cw_up_rc=0
  cw_up_start > "$_cw_up_log_tmp" 2>&1 || _cw_up_rc=$?
  if ! cw_sanitize_to up.log "$CW_E2E_RUN_DIR/up.log" \
    < "$_cw_up_log_tmp"; then
    [ "$_cw_up_rc" -ne 0 ] || _cw_up_rc=1
    rm -f "$CW_E2E_RUN_DIR/up.log"
  fi
  printf '%s\n' "$_cw_up_rc" > "$CW_E2E_RUN_DIR/up.exit"
  if [ -f "$CW_E2E_RUN_DIR/up.log" ]; then
    cat "$CW_E2E_RUN_DIR/up.log"
  fi
  rm -f "$_cw_up_log_tmp"
  _cw_up_manifest_rc=0
  cw_manifest_write "$_cw_up_rc" up || _cw_up_manifest_rc=$?
  if [ "$_cw_up_rc" -eq 0 ] && [ "$_cw_up_manifest_rc" -ne 0 ]; then
    _cw_up_rc=$_cw_up_manifest_rc
  fi
  cw_security_gate "$_cw_up_rc" || _cw_up_rc=$?
  return "$_cw_up_rc"
}

cw_cmd_drive() {
  cw_manager_lock_acquire || return 1
  _cw_cmd_drive_outer_rc=0
  cw_cmd_drive_locked "$@" || _cw_cmd_drive_outer_rc=$?
  cw_manager_lock_release
  return "$_cw_cmd_drive_outer_rc"
}

cw_cmd_drive_locked() {
  if command -v cw_cluster_cmd_drive > /dev/null 2>&1; then
    cw_cluster_cmd_drive "$@"
    return
  fi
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
      domain-expansion | domain-change)
        cw_drive_one "$_cw_drive_feature" cw_feature_domain_expansion ||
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
    cw_cmd_collect || _cw_drive_rc=$?
  done
  _cw_drive_manifest_rc=0
  cw_manifest_write "$_cw_drive_rc" drive || _cw_drive_manifest_rc=$?
  if [ "$_cw_drive_rc" -eq 0 ] && [ "$_cw_drive_manifest_rc" -ne 0 ]; then
    _cw_drive_rc=$_cw_drive_manifest_rc
  fi
  cw_security_gate "$_cw_drive_rc" || _cw_drive_rc=$?
  return "$_cw_drive_rc"
}

cw_cmd_collect() {
  cw_manager_lock_acquire || return 1
  _cw_cmd_collect_outer_rc=0
  cw_cmd_collect_locked || _cw_cmd_collect_outer_rc=$?
  cw_manager_lock_release
  return "$_cw_cmd_collect_outer_rc"
}

cw_cmd_collect_locked() {
  if command -v cw_cluster_cmd_collect > /dev/null 2>&1; then
    cw_cluster_cmd_collect
    return
  fi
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
  _cw_collect_rc=0
  cw_collect_logs || _cw_collect_rc=$?
  if [ "$_cw_collect_rc" -eq 0 ]; then
    cw_manifest_write 0 collect || _cw_collect_rc=$?
  else
    cw_manifest_write "$_cw_collect_rc" collect || true
  fi
  cw_security_gate "$_cw_collect_rc" || _cw_collect_rc=$?
  return "$_cw_collect_rc"
}

cw_cmd_doctor() {
  if ! cw_run_open; then
    cw_fail "no run to inspect"
    return 1
  fi
  _cw_doctor_rc=0
  cw_doctor || _cw_doctor_rc=$?
  _cw_doctor_manifest_rc=0
  cw_manifest_write "$_cw_doctor_rc" doctor || _cw_doctor_manifest_rc=$?
  if [ "$_cw_doctor_rc" -eq 0 ] && [ "$_cw_doctor_manifest_rc" -ne 0 ]; then
    _cw_doctor_rc=$_cw_doctor_manifest_rc
  fi
  cw_security_gate "$_cw_doctor_rc" || _cw_doctor_rc=$?
  return "$_cw_doctor_rc"
}

cw_cmd_down() {
  cw_manager_lock_acquire || return 1
  _cw_cmd_down_outer_rc=0
  cw_cmd_down_locked || _cw_cmd_down_outer_rc=$?
  cw_manager_lock_release
  return "$_cw_cmd_down_outer_rc"
}

cw_cmd_down_locked() {
  _cw_down_candidate=$(cw_run_path || true)
  if [ -z "$_cw_down_candidate" ]; then
    if [ -n "${CW_E2E_RUN_ID:-}" ] || [ -n "${CW_E2E_PROJECT:-}" ]; then
      cw_down_missing_state_check ""
      return $?
    fi
    cw_log "no run state; nothing to remove"
    return 0
  fi
  if [ ! -d "$_cw_down_candidate" ]; then
    if cw_state_load_index_for_dir "$_cw_down_candidate"; then
      cw_log "recovered run state from the shared index"
    else
      cw_down_missing_state_check "$_cw_down_candidate"
      return $?
    fi
  elif [ -f "$_cw_down_candidate/state/env" ]; then
    if ! cw_run_open; then
      cw_fail "could not load run state from $_cw_down_candidate"
      return 1
    fi
  elif cw_state_load_index_for_dir "$_cw_down_candidate"; then
    cw_log "recovered run state from the shared index"
  else
    cw_down_missing_state_check "$_cw_down_candidate"
    return $?
  fi
  mkdir -p "$CW_E2E_RUN_DIR/down"
  _cw_down_rc=0
  if [ "${CW_E2E_OWNED:-0}" = 1 ] && [ "${CW_E2E_STARTED:-0}" = 1 ]; then
    if ! cw_assert_project_generation; then
      printf 'refusing down: compose project/volumes %s belong to another run generation\n' \
        "$CW_E2E_PROJECT" > "$CW_E2E_RUN_DIR/down/down.log"
      _cw_down_rc=1
    else
      _cw_down_tmp=$(mktemp \
        "${TMPDIR:-/tmp}/certwarden-e2e-down.XXXXXX") || return 1
      if cw_compose down -v --remove-orphans > "$_cw_down_tmp" 2>&1; then
        _cw_down_rc=0
      else
        _cw_down_rc=$?
      fi
      if ! cw_sanitize_to down/down.log \
        "$CW_E2E_RUN_DIR/down/down.log" < "$_cw_down_tmp"; then
        [ "$_cw_down_rc" -ne 0 ] || _cw_down_rc=1
        rm -f "$CW_E2E_RUN_DIR/down/down.log"
      fi
      rm -f "$_cw_down_tmp"
      if [ "$_cw_down_rc" -eq 0 ]; then
        _cw_down_remaining_containers=$(cw_project_containers) ||
          _cw_down_rc=$?
        if [ "$_cw_down_rc" -eq 0 ]; then
          _cw_down_remaining_volumes=$(cw_project_volumes) ||
            _cw_down_rc=$?
        fi
        if [ "$_cw_down_rc" -eq 0 ] &&
          { [ -n "${_cw_down_remaining_containers:-}" ] ||
            [ -n "${_cw_down_remaining_volumes:-}" ]; }; then
          cw_fail "compose project $CW_E2E_PROJECT still has containers or volumes after down"
          _cw_down_rc=1
        fi
        if [ "$_cw_down_rc" -ne 0 ]; then
          cw_fail "could not verify compose cleanup for $CW_E2E_PROJECT"
        fi
      fi
    fi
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
    _cw_down_skip_prev=${CW_E2E_SKIP_INDEX+x}
    _cw_down_skip_old=${CW_E2E_SKIP_INDEX-}
    CW_E2E_SKIP_INDEX=1
    export CW_E2E_SKIP_INDEX
    if ! cw_state_write; then
      _cw_down_rc=1
      cw_fail "could not persist stopped run state; preserving index for cleanup retry"
    fi
    if [ "$_cw_down_skip_prev" = x ]; then
      CW_E2E_SKIP_INDEX=$_cw_down_skip_old
      export CW_E2E_SKIP_INDEX
    else
      unset CW_E2E_SKIP_INDEX
    fi
    if [ "$_cw_down_rc" -eq 0 ]; then
      cw_state_index_clear
      case ${CW_E2E_TMP:-} in
        "${TMPDIR:-/tmp}"/certwarden-e2e-*) rm -rf "$CW_E2E_TMP" ;;
      esac
    fi
  fi
  jq -n --argjson rc "$_cw_down_rc" \
    --arg project "$CW_E2E_PROJECT" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{rc: $rc, project: $project, finished_at: $finished_at}' \
    > "$CW_E2E_RUN_DIR/down/result.json"
  _cw_down_manifest_rc=0
  cw_manifest_write "$_cw_down_rc" down || _cw_down_manifest_rc=$?
  if [ "$_cw_down_rc" -eq 0 ] && [ "$_cw_down_manifest_rc" -ne 0 ]; then
    _cw_down_rc=$_cw_down_manifest_rc
  fi
  cw_security_gate "$_cw_down_rc" || _cw_down_rc=$?
  return "$_cw_down_rc"
}

cw_all_exit() {
  _cw_all_status=${1:-$?}
  trap - EXIT INT TERM
  # An all run must never collect, clean, or rewrite a run it did not start.
  if [ "${CW_E2E_ALL_ACTIVE:-0}" = 1 ] &&
    [ "${CW_E2E_ALL_OWNS:-0}" != 1 ]; then
    exit "$_cw_all_status"
  fi
  if [ "$_cw_all_status" -ne 0 ]; then
    cw_collect_logs || true
    if [ -f "$CW_E2E_RUN_DIR/logs/compose.log" ]; then
      cat "$CW_E2E_RUN_DIR/logs/compose.log"
    fi
  fi
  _cw_all_down_rc=0
  cw_cmd_down || _cw_all_down_rc=$?
  if [ "$_cw_all_status" -eq 0 ] && [ "$_cw_all_down_rc" -ne 0 ]; then
    _cw_all_status=$_cw_all_down_rc
  fi
  _cw_all_manifest_rc=0
  cw_manifest_write "$_cw_all_status" "${CW_E2E_ALL_COMMAND:-all}" ||
    _cw_all_manifest_rc=$?
  if [ "$_cw_all_status" -eq 0 ] && [ "$_cw_all_manifest_rc" -ne 0 ]; then
    _cw_all_status=$_cw_all_manifest_rc
  fi
  cw_security_gate "$_cw_all_status" || _cw_all_status=$?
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
