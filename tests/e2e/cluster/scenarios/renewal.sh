#!/bin/sh
# Cluster renewal scenario: a third Node renews through DNS-01 and all
# three APISIX serving endpoints converge to the new Certificate.
# Sourced by cluster/harness.sh.

cw_scenario_cluster_renewal() {
  _cw_renewal_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_renewal_started_epoch=$(date +%s)
  _cw_renewal_timeout=${CW_E2E_FEATURE_TIMEOUT_SECONDS:-300}
  _cw_renewal_node=${1:-}
  _cw_renewal_roles=0
  if cw_cluster_scenario_roles_load; then
    _cw_renewal_roles=1
  fi
  if [ -z "$_cw_renewal_node" ]; then
    if [ "$_cw_renewal_roles" -eq 1 ]; then
      _cw_renewal_node=$CW_E2E_RENEW_NODE
    else
      _cw_renewal_node=c
    fi
  fi
  if [ "$_cw_renewal_roles" -eq 1 ]; then
    [ "$_cw_renewal_node" != "$CW_E2E_CONTENTION_LEADER" ] || {
      cw_fail "renewal Node must differ from the contention leader"
      return 1
    }
    [ "$_cw_renewal_node" != "$CW_E2E_KEEP_NODE" ] || {
      cw_fail "renewal Node must differ from the keep Node"
      return 1
    }
  fi
  _cw_renewal_dir=$(cw_cluster_scenario_dir renewal) || return 1
  cw_cluster_scenario_snapshot renewal/before \
    alpha.certwarden.test || return 1
  _cw_renewal_before_fp=$(cw_cluster_scenario_fingerprint_of \
    "$CW_E2E_RUN_DIR/scenarios/renewal/before") || return 1
  _cw_renewal_before_recorded=$(cw_cluster_issued_recorded_at 1) || return 1

  cw_cluster_cycle "$_cw_renewal_node" \
    "renewal-$_cw_renewal_node" \
    -e RENEW_THRESHOLD_DAYS=30 || return 1
  _cw_renewal_log=$CW_E2E_RUN_DIR/cycles/renewal-$_cw_renewal_node.log
  cw_assert_no_cloudflare "$_cw_renewal_log" || return 1
  cw_scenario_log_has_acme "$_cw_renewal_log" || {
    cw_fail "renewal Cycle did not issue through ACME"
    return 1
  }
  cw_scenario_log_has_dns01 "$_cw_renewal_log" || {
    cw_fail "renewal Cycle did not answer DNS-01 through challtestsrv"
    return 1
  }
  if cw_scenario_log_has_occupied "$_cw_renewal_log"; then
    cw_fail "renewal Node was occupied instead of renewing"
    return 1
  fi

  cw_cluster_wait_fingerprint_change \
    "$_cw_renewal_before_fp" alpha.certwarden.test || return 1
  cw_cluster_scenario_snapshot renewal/after \
    alpha.certwarden.test || return 1
  cw_cluster_scenario_assert_snapshot_converged \
    "$CW_E2E_RUN_DIR/scenarios/renewal/after" || return 1
  cw_cluster_scenario_assert_snapshot_no_old \
    "$CW_E2E_RUN_DIR/scenarios/renewal/after" \
    "$_cw_renewal_before_fp" || return 1
  _cw_renewal_after_fp=$(cw_cluster_scenario_fingerprint_of \
    "$CW_E2E_RUN_DIR/scenarios/renewal/after") || return 1
  [ "$_cw_renewal_after_fp" != "$_cw_renewal_before_fp" ] || {
    cw_fail "renewal did not change the serving Certificate"
    return 1
  }

  cw_cluster_assert_converged renewal alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_issued_copy 1 || return 1
  cw_record_issued 1 || return 1
  _cw_renewal_issued_fp=$(jq -er '.fullchain_sha256 // empty' \
    "$CW_E2E_RUN_DIR/issued/1.json") || return 1
  [ "$_cw_renewal_issued_fp" = "$_cw_renewal_after_fp" ] || {
    cw_fail "issued copy does not match the renewed serving Certificate"
    return 1
  }
  _cw_renewal_after_recorded=$(cw_cluster_issued_recorded_at 1) || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_assert_lock_clear || return 1
  cw_cluster_scenario_record_state renewal || return 1
  jq -n \
    --arg node "$_cw_renewal_node" \
    --argjson rc "$(cat "$CW_E2E_RUN_DIR/cycles/renewal-$_cw_renewal_node.rc")" \
    --arg before "$_cw_renewal_before_fp" \
    --arg after "$_cw_renewal_after_fp" \
    --arg issued "$_cw_renewal_issued_fp" \
    --argjson recorded_before "$_cw_renewal_before_recorded" \
    --argjson recorded_after "$_cw_renewal_after_recorded" \
    --arg started_at "$_cw_renewal_started_at" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson duration_seconds \
    "$(($(date +%s) - _cw_renewal_started_epoch))" \
    --argjson timeout_seconds "$_cw_renewal_timeout" \
    '{node: $node, rc: $rc, before_sha256: $before,
      after_sha256: $after, issued_fullchain_sha256: $issued,
      issued_recorded_at_before: $recorded_before,
      issued_recorded_at_after: $recorded_after,
      started_at: $started_at, finished_at: $finished_at,
      duration_seconds: $duration_seconds,
      timeout_seconds: $timeout_seconds,
      dns01: true, acme: true}' \
    > "$_cw_renewal_dir/result.json"
  cw_cluster_record_etcd || true
}

cw_feature_cluster_renewal() {
  cw_scenario_cluster_renewal
}
