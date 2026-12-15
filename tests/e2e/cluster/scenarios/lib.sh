#!/bin/sh
# External-fault-injection helpers for issue #20 scenarios.
# Sourced after cluster/harness.sh. No product hooks: detached compose runs,
# docker kill signals, read-only Admin/etcd observations, and a test-only
# Admin proxy are the only fault-injection seams. Cleanup alone may delete
# scenario-created SSL IDs and issued copies; it is not fault injection.
#
# Helpers whose semantics differ from #21's canonical etcd-quorum helpers use
# the cw_scenario20_* namespace. In particular, sourcing this file after
# etcd-quorum.sh must never replace cw_scenario_event,
# cw_scenario_snapshot_issued, or cw_scenario_assert_issued_unchanged.

CW_E2E_SCENARIO_DIR=${CW_E2E_SCENARIO_DIR:-${CW_E2E_CLUSTER_DIR:-.}/scenarios}

cw_scenario_dir() {
  _cw_sc_dir_name=$1
  _cw_sc_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_sc_dir_name
  mkdir -p "$_cw_sc_dir"
  printf '%s\n' "$_cw_sc_dir"
}

cw_scenario20_event() {
  _cw_sc_event_scenario=$1
  _cw_sc_event_name=$2
  _cw_sc_event_data=${3:-'{}'}
  _cw_sc_event_dir=$(cw_scenario_dir "$_cw_sc_event_scenario")
  jq -cn \
    --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg event "$_cw_sc_event_name" \
    --argjson data "$_cw_sc_event_data" \
    '{time: $time, event: $event, data: $data}' \
    >> "$_cw_sc_event_dir/events.jsonl"
}

cw_scenario_require_run() {
  if ! cw_run_open; then
    cw_fail "no staged cluster run; call tests/e2e/cluster/run.sh up first"
    return 1
  fi
  if [ "${CW_E2E_STARTED:-0}" != 1 ]; then
    cw_fail "cluster run $CW_E2E_RUN_ID is not up"
    return 1
  fi
}

# Scenarios share one cluster lock key and one set of SSL ids, so concurrent
# scenario invocations must serialize. The lock is held for the whole scenario
# process and released by the kernel on exit (including signals).
cw_scenario_serial_lock() {
  if [ "${CW_SCENARIO_SERIAL_HELD:-0}" = 1 ]; then
    return 0
  fi
  if ! command -v flock > /dev/null 2>&1; then
    cw_log "flock unavailable; scenario serialization disabled"
    return 0
  fi
  mkdir -p "$CW_E2E_STATE_DIR"
  _cw_sc_serial_file=$CW_E2E_STATE_DIR/scenario.lock
  exec 9> "$_cw_sc_serial_file" || return 1
  if ! command flock -x -w "${CW_SCENARIO_LOCK_TIMEOUT:-900}" 9; then
    cw_fail "timed out waiting for another scenario to finish"
    return 1
  fi
  CW_SCENARIO_SERIAL_HELD=1
  export CW_SCENARIO_SERIAL_HELD
}

cw_scenario_serial_unlock() {
  if [ "${CW_SCENARIO_SERIAL_HELD:-0}" != 1 ]; then
    return 0
  fi
  flock -u 9 2> /dev/null || true
  CW_SCENARIO_SERIAL_HELD=0
  export CW_SCENARIO_SERIAL_HELD
}

cw_scenario_container_name() {
  printf '%s-%s\n' "$CW_E2E_PROJECT" "$1"
}

cw_scenario_cycle_start() {
  _cw_sc_start_scenario=$1
  _cw_sc_start_node=$2
  _cw_sc_start_name=$3
  shift 3
  _cw_sc_start_dir=$(cw_scenario_dir "$_cw_sc_start_scenario")
  _cw_sc_start_container=$(cw_scenario_container_name "$_cw_sc_start_name")
  _cw_sc_start_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  docker rm -f "$_cw_sc_start_container" > /dev/null 2>&1 || true
  printf '%s\n' "$_cw_sc_start_container" \
    > "$_cw_sc_start_dir/$_cw_sc_start_name.container"
  printf '%s\n' "$_cw_sc_start_at" \
    > "$_cw_sc_start_dir/$_cw_sc_start_name.started_at"
  if ! cw_compose run -d --no-deps -T --name "$_cw_sc_start_container" "$@" \
    "certwarden-$_cw_sc_start_node" run-cycle \
    > "$_cw_sc_start_dir/$_cw_sc_start_name.container-id" \
    2> "$_cw_sc_start_dir/$_cw_sc_start_name.start.err"; then
    cw_scenario20_event "$_cw_sc_start_scenario" cycle-start-failed \
      "$(jq -cn --arg name "$_cw_sc_start_name" \
        --arg node "$_cw_sc_start_node" \
        '{name: $name, node: $node}')"
    return 1
  fi
  cw_scenario20_event "$_cw_sc_start_scenario" cycle-start \
    "$(jq -cn --arg name "$_cw_sc_start_name" \
      --arg node "$_cw_sc_start_node" \
      --arg container "$_cw_sc_start_container" \
      --arg started_at "$_cw_sc_start_at" \
      '{name: $name, node: $node, container: $container,
        started_at: $started_at}')"
}

cw_scenario_cycle_signal() {
  _cw_sc_signal_scenario=$1
  _cw_sc_signal_name=$2
  _cw_sc_signal_signal=$3
  _cw_sc_signal_dir=$(cw_scenario_dir "$_cw_sc_signal_scenario")
  _cw_sc_signal_container=$(cat \
    "$_cw_sc_signal_dir/$_cw_sc_signal_name.container" 2> /dev/null || true)
  if [ -z "$_cw_sc_signal_container" ]; then
    cw_fail "no container recorded for $_cw_sc_signal_name"
    return 1
  fi
  _cw_sc_signal_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  printf '%s\n' "$_cw_sc_signal_at" \
    > "$_cw_sc_signal_dir/$_cw_sc_signal_name.kill-$_cw_sc_signal_signal.at"
  cw_scenario20_event "$_cw_sc_signal_scenario" cycle-signal \
    "$(jq -cn --arg name "$_cw_sc_signal_name" \
      --arg signal "$_cw_sc_signal_signal" \
      --arg at "$_cw_sc_signal_at" \
      '{name: $name, signal: $signal, at: $at}')"
  docker kill --signal="$_cw_sc_signal_signal" "$_cw_sc_signal_container"
}

cw_scenario_cycle_running() {
  _cw_sc_running_scenario=$1
  _cw_sc_running_name=$2
  _cw_sc_running_dir=$(cw_scenario_dir "$_cw_sc_running_scenario")
  _cw_sc_running_container=$(cat \
    "$_cw_sc_running_dir/$_cw_sc_running_name.container" 2> /dev/null || true)
  [ -n "$_cw_sc_running_container" ] || return 1
  _cw_sc_running_state=$(docker inspect --format '{{.State.Running}}' \
    "$_cw_sc_running_container" 2> /dev/null || true)
  [ "$_cw_sc_running_state" = true ]
}

cw_scenario_cycle_wait() {
  _cw_sc_wait_scenario=$1
  _cw_sc_wait_name=$2
  _cw_sc_wait_timeout=$3
  _cw_sc_wait_dir=$(cw_scenario_dir "$_cw_sc_wait_scenario")
  _cw_sc_wait_container=$(cat \
    "$_cw_sc_wait_dir/$_cw_sc_wait_name.container" 2> /dev/null || true)
  if [ -z "$_cw_sc_wait_container" ]; then
    cw_fail "no container recorded for $_cw_sc_wait_name"
    return 1
  fi
  _cw_sc_wait_rc=0
  _cw_sc_wait_out=$(timeout "${_cw_sc_wait_timeout}s" \
    docker wait "$_cw_sc_wait_container" \
    2> "$_cw_sc_wait_dir/$_cw_sc_wait_name.wait.err") || _cw_sc_wait_rc=$?
  if [ "$_cw_sc_wait_rc" -ne 0 ]; then
    cw_scenario20_event "$_cw_sc_wait_scenario" cycle-wait-failed \
      "$(jq -cn --arg name "$_cw_sc_wait_name" \
        --argjson rc "$_cw_sc_wait_rc" \
        '{name: $name, wait_rc: $rc}')"
    return "$_cw_sc_wait_rc"
  fi
  _cw_sc_wait_cycle_rc=$(printf '%s\n' "$_cw_sc_wait_out" | tail -n 1 |
    tr -d '[:space:]')
  case $_cw_sc_wait_cycle_rc in
    '' | *[!0-9]*)
      cw_fail "invalid exit code from $_cw_sc_wait_name"
      return 1
      ;;
  esac
  _cw_sc_wait_finished=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  printf '%s\n' "$_cw_sc_wait_finished" \
    > "$_cw_sc_wait_dir/$_cw_sc_wait_name.finished_at"
  printf '%s\n' "$_cw_sc_wait_cycle_rc" \
    > "$_cw_sc_wait_dir/$_cw_sc_wait_name.rc"
  mkdir -p "$CW_E2E_RUN_DIR/cycles"
  printf '%s\n' "$_cw_sc_wait_cycle_rc" \
    > "$CW_E2E_RUN_DIR/cycles/$_cw_sc_wait_name.rc"
  printf '%s\n' "$_cw_sc_wait_cycle_rc" \
    > "$CW_E2E_RUN_DIR/cycles/$_cw_sc_wait_name.exit"
  mkdir -p "${CW_E2E_TMP:-${TMPDIR:-/tmp}}"
  _cw_sc_wait_raw=${CW_E2E_TMP:-${TMPDIR:-/tmp}}/$_cw_sc_wait_scenario-$_cw_sc_wait_name.raw.log
  docker logs "$_cw_sc_wait_container" \
    > "$_cw_sc_wait_raw" 2>&1 || true
  _cw_sc_wait_sanitize_rc=0
  cw_sanitize_to "cycles/$_cw_sc_wait_name.log" \
    "$CW_E2E_RUN_DIR/cycles/$_cw_sc_wait_name.log" \
    < "$_cw_sc_wait_raw" || _cw_sc_wait_sanitize_rc=$?
  rm -f "$_cw_sc_wait_raw"
  docker rm -f "$_cw_sc_wait_container" > /dev/null 2>&1 || true
  if [ "$_cw_sc_wait_sanitize_rc" -ne 0 ]; then
    rm -f "$CW_E2E_RUN_DIR/cycles/$_cw_sc_wait_name.log"
    cw_fail "could not sanitize Cycle log for $_cw_sc_wait_name"
    return 1
  fi
  cw_scenario20_event "$_cw_sc_wait_scenario" cycle-wait \
    "$(jq -cn --arg name "$_cw_sc_wait_name" \
      --argjson rc "$_cw_sc_wait_cycle_rc" \
      --arg finished_at "$_cw_sc_wait_finished" \
      '{name: $name, rc: $rc, finished_at: $finished_at}')"
}

cw_scenario_cycle_rc() {
  cat "$CW_E2E_RUN_DIR/cycles/$1.rc"
}

cw_scenario_lock_value() {
  _cw_scenario_lock_read=$(cw_etcdctl get /locks/certwarden \
    --print-value-only 2> /dev/null) || {
      cw_fail "could not read the Cycle lock"
      return 1
    }
  printf '%s\n' "$_cw_scenario_lock_read"
}

cw_scenario_container_host_prefix() {
  _cw_sc_host_scenario=$1
  _cw_sc_host_name=$2
  _cw_sc_host_dir=$(cw_scenario_dir "$_cw_sc_host_scenario")
  _cw_sc_host_id=$(head -n 1 "$_cw_sc_host_dir/$_cw_sc_host_name.container-id" 2> /dev/null || true)
  [ -n "$_cw_sc_host_id" ] || return 1
  printf '%s
' "$(printf '%s' "$_cw_sc_host_id" | cut -c1-12)"
}

cw_scenario_assert_lock_owned_by() {
  _cw_sc_owner_scenario=$1
  _cw_sc_owner_name=$2
  _cw_sc_owner_prefix=$(cw_scenario_container_host_prefix "$_cw_sc_owner_scenario" "$_cw_sc_owner_name") || return 1
  _cw_sc_owner_marker=$(cw_scenario_lock_value) || return 1
  case $_cw_sc_owner_marker in
    "$_cw_sc_owner_prefix "*)
      return 0
      ;;
    '')
      cw_fail "lock is clear; expected $_cw_sc_owner_name to hold it"
      return 1
      ;;
    *)
      cw_fail "lock is held by another Cycle ($_cw_sc_owner_marker), not $_cw_sc_owner_name"
      return 1
      ;;
  esac
}

cw_scenario_wait_lock_held_for() {
  _cw_sc_wait_for_scenario=$1
  _cw_sc_wait_for_name=$2
  _cw_sc_wait_for_timeout=$3
  _cw_sc_wait_for_prefix=$(cw_scenario_container_host_prefix "$_cw_sc_wait_for_scenario" "$_cw_sc_wait_for_name") || return 1
  _cw_sc_wait_for_i=0
  _cw_sc_wait_for_max=$((_cw_sc_wait_for_timeout * 5))
  while [ "$_cw_sc_wait_for_i" -lt "$_cw_sc_wait_for_max" ]; do
    _cw_sc_wait_for_marker=$(cw_scenario_lock_value) || return 1
    case $_cw_sc_wait_for_marker in
      "$_cw_sc_wait_for_prefix "*)
        return 0
        ;;
      '')
        ;;
      *)
        cw_fail "lock is held by another Cycle ($_cw_sc_wait_for_marker), not $_cw_sc_wait_for_name"
        return 1
        ;;
    esac
    _cw_sc_wait_for_i=$((_cw_sc_wait_for_i + 1))
    sleep 0.2
  done
  cw_fail "lock was not acquired by $_cw_sc_wait_for_name within ${_cw_sc_wait_for_timeout}s"
  return 1
}

cw_scenario_wait_lock_held() {
  _cw_sc_wait_held_timeout=$1
  _cw_sc_wait_held_i=0
  _cw_sc_wait_held_max=$((_cw_sc_wait_held_timeout * 5))
  while [ "$_cw_sc_wait_held_i" -lt "$_cw_sc_wait_held_max" ]; do
    _cw_sc_wait_held_marker=$(cw_scenario_lock_value) || return 1
    if [ -n "$_cw_sc_wait_held_marker" ]; then
      return 0
    fi
    _cw_sc_wait_held_i=$((_cw_sc_wait_held_i + 1))
    sleep 0.2
  done
  cw_fail "lock was not acquired within ${_cw_sc_wait_held_timeout}s"
  return 1
}

cw_scenario_wait_lock_clear() {
  _cw_sc_wait_clear_timeout=$1
  _cw_sc_wait_clear_i=0
  _cw_sc_wait_clear_max=$((_cw_sc_wait_clear_timeout * 5))
  while [ "$_cw_sc_wait_clear_i" -lt "$_cw_sc_wait_clear_max" ]; do
    _cw_sc_wait_clear_marker=$(cw_scenario_lock_value) || return 1
    if [ -z "$_cw_sc_wait_clear_marker" ]; then
      return 0
    fi
    _cw_sc_wait_clear_i=$((_cw_sc_wait_clear_i + 1))
    sleep 0.2
  done
  cw_fail "lock was not released within ${_cw_sc_wait_clear_timeout}s"
  return 1
}

cw_scenario_lock_snapshot() {
  _cw_sc_lock_scenario=$1
  _cw_sc_lock_label=$2
  _cw_sc_lock_dir=$(cw_scenario_dir "$_cw_sc_lock_scenario")
  _cw_sc_lock_json=$(cw_etcdctl get /locks/certwarden \
    --write-out=json 2> /dev/null) || return 1
  _cw_sc_lock_marker=$(cw_scenario_lock_value) || return 1
  _cw_sc_lock_lease=$(printf '%s' "$_cw_sc_lock_json" | jq -r '
    if (.kvs | type) == "array" and (.kvs | length) > 0
    then ((.kvs[0].lease // 0) | tonumber? // 0)
    else 0 end' 2> /dev/null || printf '0')
  case $_cw_sc_lock_lease in
    '' | *[!0-9]*) _cw_sc_lock_lease=0 ;;
  esac
  _cw_sc_lock_hex=0
  _cw_sc_lock_ttl='{}'
  if [ "$_cw_sc_lock_lease" -gt 0 ]; then
    _cw_sc_lock_hex=$(printf '%x' "$_cw_sc_lock_lease")
    _cw_sc_lock_ttl=$(cw_etcdctl lease timetolive "$_cw_sc_lock_hex" \
      --write-out=json 2> /dev/null || printf '{}')
    [ -n "$_cw_sc_lock_ttl" ] || _cw_sc_lock_ttl='{}'
  fi
  _cw_sc_lock_state=clear
  [ -z "$_cw_sc_lock_marker" ] || _cw_sc_lock_state=held
  jq -n \
    --arg state "$_cw_sc_lock_state" \
    --arg marker "$_cw_sc_lock_marker" \
    --argjson lease "$_cw_sc_lock_lease" \
    --arg lease_hex "$_cw_sc_lock_hex" \
    --argjson ttl "$_cw_sc_lock_ttl" \
    '{state: $state, marker: $marker, lease: $lease,
      lease_hex: $lease_hex, ttl: $ttl}' \
    > "$_cw_sc_lock_dir/lock-$_cw_sc_lock_label.json"
  mkdir -p "$CW_E2E_RUN_DIR/locks"
  cp "$_cw_sc_lock_dir/lock-$_cw_sc_lock_label.json" \
    "$CW_E2E_RUN_DIR/locks/certwarden-$_cw_sc_lock_label.json"
  printf '%s\n' "$_cw_sc_lock_lease" \
    > "$_cw_sc_lock_dir/lock-$_cw_sc_lock_label.lease"
  printf '%s\n' "$_cw_sc_lock_hex" \
    > "$_cw_sc_lock_dir/lock-$_cw_sc_lock_label.lease-hex"
}

cw_scenario_revoke_lock_lease() {
  _cw_sc_revoke_scenario=$1
  _cw_sc_revoke_label=$2
  _cw_sc_revoke_dir=$(cw_scenario_dir "$_cw_sc_revoke_scenario")
  _cw_sc_revoke_hex=$(cat \
    "$_cw_sc_revoke_dir/lock-$_cw_sc_revoke_label.lease-hex" \
    2> /dev/null || true)
  if [ -z "$_cw_sc_revoke_hex" ] || [ "$_cw_sc_revoke_hex" = 0 ]; then
    return 0
  fi
  _cw_sc_revoke_rc=0
  _cw_sc_revoke_out=$(cw_etcdctl lease revoke "$_cw_sc_revoke_hex" \
    2>&1) || _cw_sc_revoke_rc=$?
  printf '%s\n' "$_cw_sc_revoke_out" \
    > "$_cw_sc_revoke_dir/lease-revoke-$_cw_sc_revoke_label.txt"
  if [ "$_cw_sc_revoke_rc" -ne 0 ]; then
    case $_cw_sc_revoke_out in
      *"lease not found"*) _cw_sc_revoke_rc=0 ;;
      *)
        cw_scenario20_event "$_cw_sc_revoke_scenario" lease-revoke-failed \
          "$(jq -cn --arg lease "$_cw_sc_revoke_hex" \
            --arg output "$_cw_sc_revoke_out" \
            '{lease: $lease, output: $output}')"
        return "$_cw_sc_revoke_rc"
        ;;
    esac
  fi
  cw_scenario20_event "$_cw_sc_revoke_scenario" lease-revoked \
    "$(jq -cn --arg lease "$_cw_sc_revoke_hex" \
      --arg output "$_cw_sc_revoke_out" \
      '{lease: $lease, output: $output}')"
  cw_scenario_wait_lock_clear 10
}

cw_scenario_admin_delete_ssl() {
  _cw_sc_delete_port=$1
  _cw_sc_delete_id=$2
  curl --silent --show-error --max-time 5 --request DELETE \
    --header "X-API-KEY: $CW_E2E_ADMIN_KEY" \
    --output /dev/null --write-out '%{http_code}' \
    "http://127.0.0.1:$_cw_sc_delete_port/apisix/admin/ssls/$_cw_sc_delete_id" \
    2> /dev/null || printf '000'
}

# Fingerprint the Certificate stored in the APISIX Admin SSL resource. This is
# distinct from cw_scenario_serving_fingerprint, which reads the TLS endpoint.
cw_scenario_ssl_resource_fingerprint() {
  _cw_sc_fp_port=$1
  _cw_sc_fp_id=$2
  _cw_sc_fp_json=$(cw_cluster_admin_request_for \
    "$_cw_sc_fp_port" "$CW_E2E_ADMIN_KEY" \
    "/apisix/admin/ssls/$_cw_sc_fp_id") || return 1
  _cw_sc_fp_cert=$(printf '%s' "$_cw_sc_fp_json" | jq -r '.value.cert // empty')
  [ -n "$_cw_sc_fp_cert" ] || return 1
  printf '%s' "$_cw_sc_fp_cert" |
    openssl x509 -noout -fingerprint -sha256 2> /dev/null |
    sed 's/^.*=//'
}

cw_scenario_wait_ssl() {
  _cw_sc_wait_ssl_id=$1
  _cw_sc_wait_ssl_port=$2
  _cw_sc_wait_ssl_timeout=$3
  _cw_sc_wait_ssl_i=0
  _cw_sc_wait_ssl_max=$((_cw_sc_wait_ssl_timeout * 5))
  while [ "$_cw_sc_wait_ssl_i" -lt "$_cw_sc_wait_ssl_max" ]; do
    _cw_sc_wait_ssl_fp=$(cw_scenario_ssl_resource_fingerprint \
      "$_cw_sc_wait_ssl_port" "$_cw_sc_wait_ssl_id" 2> /dev/null || true)
    if [ -n "$_cw_sc_wait_ssl_fp" ]; then
      printf '%s\n' "$_cw_sc_wait_ssl_fp"
      return 0
    fi
    _cw_sc_wait_ssl_i=$((_cw_sc_wait_ssl_i + 1))
    sleep 0.2
  done
  cw_fail "SSL resource $_cw_sc_wait_ssl_id did not appear on port $_cw_sc_wait_ssl_port"
  return 1
}

cw_scenario_assert_ssl_absent() {
  _cw_sc_absent_id=$1
  for _cw_sc_absent_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_sc_absent_code=$(cw_cluster_admin_status_for \
      "$_cw_sc_absent_port" "$CW_E2E_ADMIN_KEY" \
      "/apisix/admin/ssls/$_cw_sc_absent_id")
    if [ "$_cw_sc_absent_code" != 404 ]; then
      cw_fail "SSL resource $_cw_sc_absent_id is present on Admin port $_cw_sc_absent_port (HTTP $_cw_sc_absent_code)"
      return 1
    fi
  done
}

cw_scenario_assert_no_issued() {
  _cw_sc_no_issued_id=$1
  _cw_sc_no_issued_value=$(cw_etcdctl get \
    "/certwarden/issued/$_cw_sc_no_issued_id" --print-value-only \
    2> /dev/null) || {
      cw_fail "could not read issued copy $_cw_sc_no_issued_id"
      return 1
    }
  if [ -n "$_cw_sc_no_issued_value" ]; then
    cw_fail "issued copy $_cw_sc_no_issued_id exists"
    return 1
  fi
}

cw_scenario_wait_issued() {
  _cw_sc_wait_issued_id=$1
  _cw_sc_wait_issued_timeout=$2
  _cw_sc_wait_issued_i=0
  _cw_sc_wait_issued_max=$((_cw_sc_wait_issued_timeout * 5))
  while [ "$_cw_sc_wait_issued_i" -lt "$_cw_sc_wait_issued_max" ]; do
    _cw_sc_wait_issued_value=$(cw_etcdctl get \
      "/certwarden/issued/$_cw_sc_wait_issued_id" --print-value-only \
      2> /dev/null || true)
    if [ -n "$_cw_sc_wait_issued_value" ]; then
      return 0
    fi
    _cw_sc_wait_issued_i=$((_cw_sc_wait_issued_i + 1))
    sleep 0.2
  done
  cw_fail "issued copy $_cw_sc_wait_issued_id was not written within ${_cw_sc_wait_issued_timeout}s"
  return 1
}

cw_scenario_expect_cycle_rc() {
  _cw_sc_expect_name=$1
  _cw_sc_expect_rc=$2
  _cw_sc_expect_actual=$(cw_scenario_cycle_rc "$_cw_sc_expect_name")
  if [ "$_cw_sc_expect_actual" != "$_cw_sc_expect_rc" ]; then
    cw_fail "Cycle $_cw_sc_expect_name exited $_cw_sc_expect_actual, expected $_cw_sc_expect_rc"
    return 1
  fi
}

cw_scenario20_snapshot_issued() {
  _cw_sc_issued_scenario=$1
  _cw_sc_issued_id=$2
  _cw_sc_issued_label=$3
  _cw_sc_issued_dir=$(cw_scenario_dir "$_cw_sc_issued_scenario")
  cw_record_issued "$_cw_sc_issued_id" || return 1
  cp "$CW_E2E_RUN_DIR/issued/$_cw_sc_issued_id.json" \
    "$_cw_sc_issued_dir/issued-$_cw_sc_issued_label.json"
}

cw_scenario_record_apisix_id() {
  _cw_sc_record_scenario=$1
  _cw_sc_record_id=$2
  _cw_sc_record_dir=$(cw_scenario_dir "$_cw_sc_record_scenario")
  for _cw_sc_record_spec in \
    "1:$CW_E2E_APISIX1_ADMIN_PORT" \
    "2:$CW_E2E_APISIX2_ADMIN_PORT" \
    "3:$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_sc_record_node=${_cw_sc_record_spec%%:*}
    _cw_sc_record_port=${_cw_sc_record_spec#*:}
    cw_cluster_record_apisix "apisix$_cw_sc_record_node" \
      "$_cw_sc_record_port" "$_cw_sc_record_id"
    cp "$CW_E2E_RUN_DIR/apisix/ssl-$_cw_sc_record_id-apisix$_cw_sc_record_node.json" \
      "$_cw_sc_record_dir/ssl-$_cw_sc_record_id-apisix$_cw_sc_record_node.json" \
      2> /dev/null || true
  done
}

cw_scenario_cleanup_id() {
  _cw_sc_cleanup_scenario=$1
  _cw_sc_cleanup_id_value=$2
  _cw_sc_cleanup_dir=$(cw_scenario_dir "$_cw_sc_cleanup_scenario")
  for _cw_sc_cleanup_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_sc_cleanup_code=$(cw_scenario_admin_delete_ssl \
      "$_cw_sc_cleanup_port" "$_cw_sc_cleanup_id_value")
    printf 'DELETE ssl/%s on %s -> %s\n' \
      "$_cw_sc_cleanup_id_value" "$_cw_sc_cleanup_port" \
      "$_cw_sc_cleanup_code" \
      >> "$_cw_sc_cleanup_dir/cleanup.log"
  done
  cw_etcdctl del "/certwarden/issued/$_cw_sc_cleanup_id_value" \
    >> "$_cw_sc_cleanup_dir/cleanup.log" 2>&1 || true
  _cw_sc_cleanup_i=0
  while [ "$_cw_sc_cleanup_i" -lt 50 ]; do
    if cw_scenario_assert_ssl_absent "$_cw_sc_cleanup_id_value" \
      > /dev/null 2>&1 &&
      cw_scenario_assert_no_issued "$_cw_sc_cleanup_id_value" \
        > /dev/null 2>&1; then
      cw_scenario20_event "$_cw_sc_cleanup_scenario" state-cleaned \
        "$(jq -cn --arg id "$_cw_sc_cleanup_id_value" '{id: $id}')"
      return 0
    fi
    _cw_sc_cleanup_i=$((_cw_sc_cleanup_i + 1))
    sleep 0.2
  done
  cw_fail "SSL resource/issued copy $_cw_sc_cleanup_id_value was not removed"
  return 1
}

cw_scenario_host_gateway() {
  _cw_sc_gateway=$(docker network inspect \
    "${CW_E2E_PROJECT}_cluster-e2e" \
    --format '{{(index .IPAM.Config 0).Gateway}}' 2> /dev/null || true)
  if [ -z "$_cw_sc_gateway" ]; then
    _cw_sc_gateway=172.17.0.1
  fi
  printf '%s\n' "$_cw_sc_gateway"
}

cw_scenario_proxy_start() {
  _cw_sc_proxy_scenario=$1
  _cw_sc_proxy_mode=$2
  _cw_sc_proxy_target_port=$3
  _cw_sc_proxy_dir=$(cw_scenario_dir "$_cw_sc_proxy_scenario")
  _cw_sc_proxy_port_file=$_cw_sc_proxy_dir/proxy-$_cw_sc_proxy_mode.port
  _cw_sc_proxy_release=$_cw_sc_proxy_dir/proxy-$_cw_sc_proxy_mode.release
  _cw_sc_proxy_log=$_cw_sc_proxy_dir/proxy-$_cw_sc_proxy_mode.jsonl
  _cw_sc_proxy_out=$_cw_sc_proxy_dir/proxy-$_cw_sc_proxy_mode.out
  _cw_sc_proxy_pid_file=$_cw_sc_proxy_dir/proxy-$_cw_sc_proxy_mode.pid
  rm -f "$_cw_sc_proxy_port_file" "$_cw_sc_proxy_release" \
    "$_cw_sc_proxy_log" "$_cw_sc_proxy_out"
  nohup python3 "$CW_E2E_SCENARIO_DIR/admin_proxy.py" \
    --mode "$_cw_sc_proxy_mode" \
    --target "http://127.0.0.1:$_cw_sc_proxy_target_port" \
    --port-file "$_cw_sc_proxy_port_file" \
    --release-file "$_cw_sc_proxy_release" \
    --log "$_cw_sc_proxy_log" \
    9>&- > "$_cw_sc_proxy_out" 2>&1 &
  _cw_sc_proxy_pid=$!
  printf '%s\n' "$_cw_sc_proxy_pid" > "$_cw_sc_proxy_pid_file"
  _cw_sc_proxy_i=0
  while [ ! -s "$_cw_sc_proxy_port_file" ]; do
    if ! kill -0 "$_cw_sc_proxy_pid" 2> /dev/null; then
      cat "$_cw_sc_proxy_out" >&2 || true
      cw_fail "Admin proxy exited before listening"
      return 1
    fi
    _cw_sc_proxy_i=$((_cw_sc_proxy_i + 1))
    if [ "$_cw_sc_proxy_i" -gt 200 ]; then
      cw_fail "Admin proxy did not start"
      return 1
    fi
    sleep 0.05
  done
  cw_scenario20_event "$_cw_sc_proxy_scenario" proxy-started \
    "$(jq -cn --arg mode "$_cw_sc_proxy_mode" \
      --arg port "$(cat "$_cw_sc_proxy_port_file")" \
      --arg target_port "$_cw_sc_proxy_target_port" \
      '{mode: $mode, port: $port, target_port: $target_port}')"
  cat "$_cw_sc_proxy_port_file"
}

cw_scenario_proxy_release() {
  _cw_sc_release_scenario=$1
  _cw_sc_release_mode=$2
  _cw_sc_release_dir=$(cw_scenario_dir "$_cw_sc_release_scenario")
  : > "$_cw_sc_release_dir/proxy-$_cw_sc_release_mode.release"
  cw_scenario20_event "$_cw_sc_release_scenario" proxy-released \
    "$(jq -cn --arg mode "$_cw_sc_release_mode" '{mode: $mode}')"
}

cw_scenario_proxy_stop() {
  _cw_sc_stop_scenario=$1
  _cw_sc_stop_mode=$2
  _cw_sc_stop_dir=$(cw_scenario_dir "$_cw_sc_stop_scenario")
  _cw_sc_stop_pid_file=$_cw_sc_stop_dir/proxy-$_cw_sc_stop_mode.pid
  [ -f "$_cw_sc_stop_pid_file" ] || return 0
  _cw_sc_stop_pid=$(cat "$_cw_sc_stop_pid_file" 2> /dev/null || true)
  if [ -n "$_cw_sc_stop_pid" ]; then
    kill "$_cw_sc_stop_pid" 2> /dev/null || true
    wait "$_cw_sc_stop_pid" 2> /dev/null || true
  fi
  rm -f "$_cw_sc_stop_pid_file"
}

cw_scenario_begin() {
  CW_SCENARIO_NAME=$1
  CW_SCENARIO_TIER=$2
  CW_SCENARIO_TIMEOUT=$3
  CW_SCENARIO_TIMING_SENSITIVE=$4
  CW_SCENARIO_STARTED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  CW_SCENARIO_STARTED_EPOCH=$(date +%s)
  export CW_SCENARIO_NAME CW_SCENARIO_TIER CW_SCENARIO_TIMEOUT
  export CW_SCENARIO_TIMING_SENSITIVE CW_SCENARIO_STARTED_AT
  export CW_SCENARIO_STARTED_EPOCH
  _cw_sc_begin_dir=$(cw_scenario_dir "$CW_SCENARIO_NAME")
  rm -f "$_cw_sc_begin_dir/result.json" \
    "$CW_E2E_RUN_DIR/features/$CW_SCENARIO_NAME.json"
  jq -n \
    --arg name "$CW_SCENARIO_NAME" \
    --argjson issue 20 \
    --argjson parent 14 \
    --arg tier "$CW_SCENARIO_TIER" \
    --argjson timing_sensitive "$CW_SCENARIO_TIMING_SENSITIVE" \
    --argjson timeout_seconds "$CW_SCENARIO_TIMEOUT" \
    --arg topology "$CW_E2E_TOPOLOGY" \
    --argjson simulation "$CW_E2E_SIMULATION" \
    --arg started_at "$CW_SCENARIO_STARTED_AT" \
    '{name: $name, issue: $issue, parent: $parent, tier: $tier,
      timing_sensitive: $timing_sensitive,
      timeout_seconds: $timeout_seconds, topology: $topology,
      simulation: $simulation, started_at: $started_at,
      simulation_note: "single-host Docker Compose simulation; not real three-host proof"}' \
    > "$_cw_sc_begin_dir/scenario.json"
  cw_scenario20_event "$CW_SCENARIO_NAME" scenario-started \
    "$(jq -cn --arg name "$CW_SCENARIO_NAME" '{name: $name}')"
}

cw_scenario_finish() {
  _cw_sc_finish_rc=$1
  _cw_sc_finish_dir=$(cw_scenario_dir "$CW_SCENARIO_NAME")
  _cw_sc_finish_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_sc_finish_epoch=$(date +%s)
  _cw_sc_finish_result=failure
  [ "$_cw_sc_finish_rc" -eq 0 ] && _cw_sc_finish_result=success
  jq -n \
    --arg name "$CW_SCENARIO_NAME" \
    --argjson issue 20 \
    --argjson parent 14 \
    --arg tier "$CW_SCENARIO_TIER" \
    --argjson timing_sensitive "$CW_SCENARIO_TIMING_SENSITIVE" \
    --argjson timeout_seconds "$CW_SCENARIO_TIMEOUT" \
    --arg topology "$CW_E2E_TOPOLOGY" \
    --argjson simulation "$CW_E2E_SIMULATION" \
    --arg started_at "$CW_SCENARIO_STARTED_AT" \
    --arg finished_at "$_cw_sc_finish_at" \
    --argjson duration_seconds \
    "$((_cw_sc_finish_epoch - CW_SCENARIO_STARTED_EPOCH))" \
    --arg result "$_cw_sc_finish_result" \
    --argjson rc "$_cw_sc_finish_rc" \
    '{name: $name, issue: $issue, parent: $parent, tier: $tier,
      timing_sensitive: $timing_sensitive,
      timeout_seconds: $timeout_seconds, topology: $topology,
      simulation: $simulation, started_at: $started_at,
      finished_at: $finished_at, duration_seconds: $duration_seconds,
      result: $result, rc: $rc,
      simulation_note: "single-host Docker Compose simulation; not real three-host proof"}' \
    > "$_cw_sc_finish_dir/result.json"
  cw_scenario20_event "$CW_SCENARIO_NAME" scenario-finished \
    "$(jq -cn --arg result "$_cw_sc_finish_result" \
      --argjson rc "$_cw_sc_finish_rc" \
      '{result: $result, rc: $rc}')"
  cw_record_feature "$CW_SCENARIO_NAME" "$_cw_sc_finish_rc" \
    "$CW_SCENARIO_STARTED_AT" "$CW_SCENARIO_TIMEOUT" \
    "$CW_SCENARIO_STARTED_EPOCH"
  return "$_cw_sc_finish_rc"
}

# Restore only resources owned by this scenario. Evidence is left in place.
cw_scenario_emergency_cleanup() {
  _cw_sc_emerg_scenario=$1
  _cw_sc_emerg_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_sc_emerg_scenario
  [ -d "$_cw_sc_emerg_dir" ] || return 0
  for _cw_sc_emerg_pid_file in "$_cw_sc_emerg_dir"/proxy-*.pid; do
    [ -f "$_cw_sc_emerg_pid_file" ] || continue
    _cw_sc_emerg_pid=$(cat "$_cw_sc_emerg_pid_file" 2> /dev/null || true)
    if [ -n "$_cw_sc_emerg_pid" ]; then
      kill "$_cw_sc_emerg_pid" 2> /dev/null || true
    fi
    rm -f "$_cw_sc_emerg_pid_file"
  done
  for _cw_sc_emerg_container_file in \
    "$_cw_sc_emerg_dir"/*.container; do
    [ -f "$_cw_sc_emerg_container_file" ] || continue
    _cw_sc_emerg_container=$(cat \
      "$_cw_sc_emerg_container_file" 2> /dev/null || true)
    if [ -n "$_cw_sc_emerg_container" ]; then
      docker rm -f "$_cw_sc_emerg_container" > /dev/null 2>&1 || true
    fi
  done
  for _cw_sc_emerg_lease_file in \
    "$_cw_sc_emerg_dir"/lock-*.lease-hex; do
    [ -f "$_cw_sc_emerg_lease_file" ] || continue
    _cw_sc_emerg_lease=$(cat "$_cw_sc_emerg_lease_file" 2> /dev/null || true)
    if [ -z "$_cw_sc_emerg_lease" ] || [ "$_cw_sc_emerg_lease" = 0 ]; then
      continue
    fi
    # Never revoke another scenario's lease: only clean up a lease whose
    # lock marker belongs to a container started by this scenario.
    _cw_sc_emerg_lock_json=${_cw_sc_emerg_lease_file%.lease-hex}.json
    _cw_sc_emerg_marker=$(jq -r '.marker // empty' \
      "$_cw_sc_emerg_lock_json" 2> /dev/null || true)
    _cw_sc_emerg_owner=${_cw_sc_emerg_marker%% *}
    _cw_sc_emerg_owned=false
    for _cw_sc_emerg_id_file in "$_cw_sc_emerg_dir"/*.container-id; do
      [ -f "$_cw_sc_emerg_id_file" ] || continue
      _cw_sc_emerg_prefix=$(head -n 1 "$_cw_sc_emerg_id_file" 2> /dev/null |
        cut -c1-12)
      if [ -n "$_cw_sc_emerg_prefix" ] &&
        [ "$_cw_sc_emerg_owner" = "$_cw_sc_emerg_prefix" ]; then
        _cw_sc_emerg_owned=true
        break
      fi
    done
    if [ "$_cw_sc_emerg_owned" = true ]; then
      cw_etcdctl lease revoke "$_cw_sc_emerg_lease" > /dev/null 2>&1 || true
    fi
  done
  cw_compose unpause pebble challtestsrv > /dev/null 2>&1 || true
  cw_compose start pebble challtestsrv > /dev/null 2>&1 || true
}

cw_scenario_assert_converged_id() {
  _cw_sc_conv_name=$1
  _cw_sc_conv_sni=$2
  _cw_sc_conv_id=$3
  shift 3
  cw_cluster_assert_converged "$_cw_sc_conv_name" "$_cw_sc_conv_sni" "$@" ||
    return 1
  for _cw_sc_conv_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_sc_conv_fp=$(cw_scenario_ssl_resource_fingerprint \
      "$_cw_sc_conv_port" "$_cw_sc_conv_id") || return 1
    [ -n "$_cw_sc_conv_fp" ] || return 1
  done
}

cw_scenario20_assert_issued_unchanged() {
  _cw_sc_unchanged_before=$1
  _cw_sc_unchanged_after=$2
  _cw_sc_unchanged_before_recorded=$(jq -r '.recorded_at // empty' \
    "$_cw_sc_unchanged_before") || return 1
  _cw_sc_unchanged_after_recorded=$(jq -r '.recorded_at // empty' \
    "$_cw_sc_unchanged_after") || return 1
  _cw_sc_unchanged_before_fp=$(jq -r '.fullchain_sha256 // empty' \
    "$_cw_sc_unchanged_before") || return 1
  _cw_sc_unchanged_after_fp=$(jq -r '.fullchain_sha256 // empty' \
    "$_cw_sc_unchanged_after") || return 1
  [ -n "$_cw_sc_unchanged_before_recorded" ] || return 1
  [ "$_cw_sc_unchanged_before_recorded" = \
    "$_cw_sc_unchanged_after_recorded" ] || {
      cw_fail "issued copy recorded_at changed"
      return 1
    }
  [ -n "$_cw_sc_unchanged_before_fp" ] || return 1
  [ "$_cw_sc_unchanged_before_fp" = "$_cw_sc_unchanged_after_fp" ] || {
    cw_fail "issued copy Certificate changed"
    return 1
  }
}
