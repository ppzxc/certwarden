#!/bin/sh
# Concurrent Cycle contention and follow-up keep scenario.
# Sourced by cluster/harness.sh.

cw_contention_run_node() {
  cw_cluster_cycle "$1" "$2" -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0
}

cw_scenario_contention() {
  _cw_contention_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_contention_started_epoch=$(date +%s)
  _cw_contention_timeout=${CW_E2E_FEATURE_TIMEOUT_SECONDS:-300}
  _cw_contention_dir=$(cw_cluster_scenario_dir contention) || return 1
  _cw_contention_batch_rc=0
  cw_cluster_assert_empty || return 1
  cw_cluster_cycle_concurrent \
    contention cw_contention_run_node a b c ||
    _cw_contention_batch_rc=$?

  _cw_contention_leader=
  _cw_contention_acme_count=0
  for _cw_contention_node in a b c; do
    _cw_contention_log=$CW_E2E_RUN_DIR/cycles/contention-$_cw_contention_node.log
    _cw_contention_rc_file=$CW_E2E_RUN_DIR/cycles/contention-$_cw_contention_node.rc
    if [ ! -f "$_cw_contention_rc_file" ]; then
      cw_fail "contention Cycle $_cw_contention_node has no exit code"
      return 1
    fi
    _cw_contention_rc=$(cat "$_cw_contention_rc_file")
    _cw_contention_acme=false
    _cw_contention_occupied=false
    _cw_contention_role=keep
    if cw_scenario_log_has_acme "$_cw_contention_log"; then
      _cw_contention_acme=true
      _cw_contention_role=leader
      _cw_contention_leader=$_cw_contention_node
      _cw_contention_acme_count=$((_cw_contention_acme_count + 1))
    elif cw_scenario_log_has_occupied "$_cw_contention_log"; then
      _cw_contention_occupied=true
      _cw_contention_role=occupied
    fi
    jq -n \
      --arg node "$_cw_contention_node" \
      --argjson rc "${_cw_contention_rc:-1}" \
      --arg role "$_cw_contention_role" \
      --argjson acme "$_cw_contention_acme" \
      --argjson occupied "$_cw_contention_occupied" \
      --arg log "cycles/contention-$_cw_contention_node.log" \
      '{node: $node, rc: $rc, role: $role, acme: $acme,
        occupied: $occupied, log: $log}' \
      > "$_cw_contention_dir/node-$_cw_contention_node.json"
    if [ "${_cw_contention_rc:-1}" -ne 0 ]; then
      cw_fail "contention Cycle $_cw_contention_node exited $_cw_contention_rc"
      return 1
    fi
    cw_assert_no_cloudflare "$_cw_contention_log" || return 1
  done
  if [ "$_cw_contention_batch_rc" -ne 0 ]; then
    cw_fail "one or more concurrent Cycles failed"
    return 1
  fi
  if [ "$_cw_contention_acme_count" -ne 1 ] ||
    [ -z "$_cw_contention_leader" ]; then
    cw_fail "expected exactly one ACME leader, found $_cw_contention_acme_count"
    return 1
  fi

  cw_cluster_assert_converged contention alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_issued_copy 1 || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_assert_lock_clear || return 1
  cw_cluster_scenario_snapshot contention/after \
    alpha.certwarden.test || return 1
  cw_cluster_scenario_assert_snapshot_converged \
    "$CW_E2E_RUN_DIR/scenarios/contention/after" || return 1
  cw_cluster_scenario_record_state contention || return 1
  cw_cluster_scenario_roles_write "$_cw_contention_leader" || return 1
  jq -s \
    --arg leader "$_cw_contention_leader" \
    --arg sni alpha.certwarden.test \
    --arg started_at "$_cw_contention_started_at" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson duration_seconds \
    "$(($(date +%s) - _cw_contention_started_epoch))" \
    --argjson timeout_seconds "$_cw_contention_timeout" \
    '{leader: $leader, sni: $sni, started_at: $started_at,
      finished_at: $finished_at, duration_seconds: $duration_seconds,
      timeout_seconds: $timeout_seconds, nodes: .}' \
    "$_cw_contention_dir"/node-?.json \
    > "$_cw_contention_dir/result.json"
  cw_cluster_record_etcd || true
}

cw_scenario_keep() {
  _cw_keep_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_keep_started_epoch=$(date +%s)
  _cw_keep_timeout=${CW_E2E_FEATURE_TIMEOUT_SECONDS:-180}
  _cw_keep_node=${1:-}
  if [ -z "$_cw_keep_node" ]; then
    cw_cluster_scenario_roles_load || {
      cw_fail "no contention roles; run contention first"
      return 1
    }
    _cw_keep_node=$CW_E2E_KEEP_NODE
  elif cw_cluster_scenario_roles_load; then
    [ "$_cw_keep_node" != "$CW_E2E_CONTENTION_LEADER" ] || {
      cw_fail "keep Node must differ from the contention leader"
      return 1
    }
  fi
  _cw_keep_dir=$(cw_cluster_scenario_dir keep) || return 1
  cw_cluster_scenario_snapshot keep/before \
    alpha.certwarden.test || return 1
  _cw_keep_before_fp=$(cw_cluster_scenario_fingerprint_of \
    "$CW_E2E_RUN_DIR/scenarios/keep/before") || return 1
  _cw_keep_before_recorded=$(cw_cluster_issued_recorded_at 1) || return 1
  _cw_keep_before_update=$(cw_cluster_ssl_update_time \
    "$CW_E2E_APISIX1_ADMIN_PORT" 1) || return 1

  cw_cluster_cycle_keep "$_cw_keep_node" "keep-$_cw_keep_node" || return 1
  _cw_keep_log=$CW_E2E_RUN_DIR/cycles/keep-$_cw_keep_node.log
  cw_assert_no_cloudflare "$_cw_keep_log" || return 1
  cw_scenario_assert_no_acme "$_cw_keep_log" || return 1
  if cw_scenario_log_has_occupied "$_cw_keep_log"; then
    cw_fail "keep Node was occupied instead of keeping the Certificate"
    return 1
  fi

  _cw_keep_after_recorded=$(cw_cluster_issued_recorded_at 1) || return 1
  [ "$_cw_keep_after_recorded" = "$_cw_keep_before_recorded" ] || {
    cw_fail "keep Cycle rewrote the issued copy"
    return 1
  }
  _cw_keep_after_update=$(cw_cluster_ssl_update_time \
    "$CW_E2E_APISIX1_ADMIN_PORT" 1) || return 1
  [ "$_cw_keep_after_update" = "$_cw_keep_before_update" ] || {
    cw_fail "keep Cycle wrote the SSL resource"
    return 1
  }
  cw_cluster_scenario_snapshot keep/after \
    alpha.certwarden.test || return 1
  _cw_keep_after_fp=$(cw_cluster_scenario_fingerprint_of \
    "$CW_E2E_RUN_DIR/scenarios/keep/after") || return 1
  [ "$_cw_keep_after_fp" = "$_cw_keep_before_fp" ] || {
    cw_fail "keep Cycle changed the serving Certificate"
    return 1
  }
  cw_cluster_scenario_assert_snapshot_converged \
    "$CW_E2E_RUN_DIR/scenarios/keep/after" || return 1
  cw_assert_lock_clear || return 1
  cw_cluster_scenario_record_state keep || return 1
  jq -n \
    --arg node "$_cw_keep_node" \
    --argjson rc "$(cat "$CW_E2E_RUN_DIR/cycles/keep-$_cw_keep_node.rc")" \
    --arg before "$_cw_keep_before_fp" \
    --arg after "$_cw_keep_after_fp" \
    --argjson recorded_before "$_cw_keep_before_recorded" \
    --argjson recorded_after "$_cw_keep_after_recorded" \
    --argjson ssl_update_before "$_cw_keep_before_update" \
    --argjson ssl_update_after "$_cw_keep_after_update" \
    --arg started_at "$_cw_keep_started_at" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson duration_seconds \
    "$(($(date +%s) - _cw_keep_started_epoch))" \
    --argjson timeout_seconds "$_cw_keep_timeout" \
    '{node: $node, rc: $rc, before_sha256: $before,
      after_sha256: $after, issued_recorded_at_before: $recorded_before,
      issued_recorded_at_after: $recorded_after,
      ssl_update_time_before: $ssl_update_before,
      ssl_update_time_after: $ssl_update_after,
      started_at: $started_at, finished_at: $finished_at,
      duration_seconds: $duration_seconds,
      timeout_seconds: $timeout_seconds,
      acme: false, ssl_write: false}' \
    > "$_cw_keep_dir/result.json"
  cw_cluster_record_etcd || true
}

cw_feature_cluster_contention() {
  cw_scenario_contention
}

cw_feature_cluster_keep() {
  cw_scenario_keep
}
