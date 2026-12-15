#!/bin/sh
# Nightly/manual: CA or DNS dependency failure during a forced renew.
# Proves no partial issued-copy/SSL writes, serving continuity, and recovery
# on the next Cycle. Faults are external Compose lifecycle actions only.

cw_scenario_ca_dns_failure_case() {
  _cw_cdf_name=$1
  _cw_cdf_dependency=$2
  _cw_cdf_label=$3
  _cw_cdf_baseline=$4
  _cw_cdf_failure_node=$5
  _cw_cdf_recovery_node=$6
  _cw_cdf_sni=alpha.certwarden.test
  _cw_cdf_dir=$(cw_scenario_path "$_cw_cdf_name")
  _cw_cdf_before="$_cw_cdf_dir/state/$_cw_cdf_label-before.json"
  cw_scenario_state "$_cw_cdf_name" "$_cw_cdf_label-before" || return 1
  cw_scenario_record_serving_all \
    "$_cw_cdf_name" "$_cw_cdf_label-before" "$_cw_cdf_sni" || return 1
  cw_scenario_assert_serving_all \
    "$_cw_cdf_name" "$_cw_cdf_label-before" "$_cw_cdf_baseline" || return 1

  # Pebble keeps CA accounts in memory, so a stop/start would turn this
  # into a CA re-initialization. The dependency policy uses pause/unpause
  # for Pebble and stop/start for stateless challtestsrv.
  _cw_cdf_fault_action=$(cw_scenario_dependency_policy \
    "$_cw_cdf_dependency" fault) || {
      cw_fail "unknown dependency $_cw_cdf_dependency"
      return 1
    }
  _cw_cdf_restore_action=$(cw_scenario_dependency_policy \
    "$_cw_cdf_dependency" restore) || {
      cw_fail "unknown dependency $_cw_cdf_dependency"
      return 1
    }
  _cw_cdf_started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_cdf_rc=0
  cw_run_logged append "scenarios/$_cw_cdf_name/compose-faults.log" \
    "$_cw_cdf_dir/compose-faults.log" \
    cw_compose "$_cw_cdf_fault_action" "$_cw_cdf_dependency" ||
    _cw_cdf_rc=$?
  cw_scenario_fault "$_cw_cdf_name" "$_cw_cdf_fault_action" \
    "$_cw_cdf_dependency" "$_cw_cdf_rc" "$_cw_cdf_started" \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  [ "$_cw_cdf_rc" -eq 0 ] || return 1
  cw_scenario_record_dependencies \
    "$_cw_cdf_name" "$_cw_cdf_label-dependency-down" || return 1

  _cw_cdf_attempt="ca-dns-failure-$_cw_cdf_label-attempt"
  _cw_cdf_attempt_rc=0
  cw_cluster_cycle "$_cw_cdf_failure_node" "$_cw_cdf_attempt" \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=30 || _cw_cdf_attempt_rc=$?
  [ "$_cw_cdf_attempt_rc" -ne 0 ] || {
    cw_fail "$_cw_cdf_dependency failure did not fail the forced renew Cycle"
    return 1
  }
  cw_scenario_assert_dependency_failure \
    "$_cw_cdf_label" \
    "$CW_E2E_RUN_DIR/cycles/$_cw_cdf_attempt.log" || return 1
  cw_scenario_state "$_cw_cdf_name" "$_cw_cdf_label-failed" || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_issued_copy 1 || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_scenario_record_serving_all \
    "$_cw_cdf_name" "$_cw_cdf_label-failed" "$_cw_cdf_sni" || return 1
  cw_scenario_assert_serving_all \
    "$_cw_cdf_name" "$_cw_cdf_label-failed" "$_cw_cdf_baseline" || return 1
  cw_scenario_assert_unchanged \
    "$_cw_cdf_before" \
    "$_cw_cdf_dir/state/$_cw_cdf_label-failed.json" || return 1
  cw_assert_lock_clear || return 1
  cw_scenario_record_dependencies \
    "$_cw_cdf_name" "$_cw_cdf_label-failed" || return 1

  _cw_cdf_started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_cdf_rc=0
  cw_run_logged append "scenarios/$_cw_cdf_name/compose-faults.log" \
    "$_cw_cdf_dir/compose-faults.log" \
    cw_compose "$_cw_cdf_restore_action" "$_cw_cdf_dependency" ||
    _cw_cdf_rc=$?
  cw_scenario_fault "$_cw_cdf_name" "$_cw_cdf_restore_action" \
    "$_cw_cdf_dependency" "$_cw_cdf_rc" "$_cw_cdf_started" \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  [ "$_cw_cdf_rc" -eq 0 ] || return 1
  cw_scenario_dependency_policy "$_cw_cdf_dependency" wait || return 1
  cw_scenario_record_dependencies \
    "$_cw_cdf_name" "$_cw_cdf_label-restored" || return 1

  _cw_cdf_recovery="ca-dns-failure-$_cw_cdf_label-recovery"
  cw_cluster_cycle "$_cw_cdf_recovery_node" "$_cw_cdf_recovery" \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=30 || return 1
  cw_assert_no_cloudflare \
    "$CW_E2E_RUN_DIR/cycles/$_cw_cdf_recovery.log" || return 1
  cw_scenario_wait_changed_ports \
    "$_cw_cdf_name" "$_cw_cdf_label-recovered" \
    "$_cw_cdf_sni" "$_cw_cdf_baseline" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" || return 1
  _cw_cdf_new=$(cw_scenario_serving_fingerprint \
    "$CW_E2E_APISIX1_SSL_PORT" "$_cw_cdf_sni")
  [ -n "$_cw_cdf_new" ] && [ "$_cw_cdf_new" != "$_cw_cdf_baseline" ] || {
    cw_fail "recovered Cycle did not replace the serving Certificate"
    return 1
  }
  cw_scenario_record_serving_all \
    "$_cw_cdf_name" "$_cw_cdf_label-recovered" "$_cw_cdf_sni" || return 1
  cw_scenario_assert_serving_all \
    "$_cw_cdf_name" "$_cw_cdf_label-recovered" "$_cw_cdf_new" || return 1
  cw_scenario_state "$_cw_cdf_name" "$_cw_cdf_label-recovered" || return 1
  cw_assert_lock_clear || return 1

  _cw_cdf_before_recorded=$(jq -r '.issued.recorded_at // 0' \
    "$_cw_cdf_before")
  _cw_cdf_after_recorded=$(jq -r '.issued.recorded_at // 0' \
    "$_cw_cdf_dir/state/$_cw_cdf_label-recovered.json")
  [ "$_cw_cdf_after_recorded" -gt "$_cw_cdf_before_recorded" ] || {
    cw_fail "recovered Cycle did not record a new issued copy"
    return 1
  }
  jq -n \
    --arg dependency "$_cw_cdf_dependency" \
    --arg result success \
    --argjson attempt_rc "$_cw_cdf_attempt_rc" \
    --arg baseline "$_cw_cdf_baseline" \
    --arg recovered "$_cw_cdf_new" \
    --argjson issued_before "$_cw_cdf_before_recorded" \
    --argjson issued_after "$_cw_cdf_after_recorded" \
    --arg failure_node "$_cw_cdf_failure_node" \
    --arg recovery_node "$_cw_cdf_recovery_node" \
    '{dependency: $dependency, result: $result,
      failure_node: $failure_node, recovery_node: $recovery_node,
      failed_cycle_rc: $attempt_rc, baseline_sha256: $baseline,
      recovered_sha256: $recovered,
      issued_recorded_at_before: $issued_before,
      issued_recorded_at_after: $issued_after,
      lock_clear: true, no_partial_writes: true,
      issued_namespace_unchanged: true, ssl_namespace_unchanged: true,
      serving_unchanged_during_failure: true}' \
    > "$_cw_cdf_dir/state/$_cw_cdf_label-result.json"
  _CW_SCENARIO_CA_DNS_NEW_FP=$_cw_cdf_new
  return 0
}

cw_scenario_ca_dns_failure_run() {
  _cw_cdf_name=ca-dns-failure
  _cw_cdf_sni=alpha.certwarden.test
  cw_scenario_init "$_cw_cdf_name" || return 1
  cw_scenario_restore_services "$_cw_cdf_name" initial || return 1
  cw_scenario_ensure_base "$_cw_cdf_name" "$_cw_cdf_sni" || return 1

  _cw_cdf_run_baseline=$(cw_scenario_wait_converged \
    "$_cw_cdf_name" baseline "$_cw_cdf_sni" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT") || return 1
  cw_scenario_record_serving_all \
    "$_cw_cdf_name" baseline "$_cw_cdf_sni" || return 1
  cw_scenario_state "$_cw_cdf_name" baseline || return 1
  cw_scenario_record_dependencies "$_cw_cdf_name" baseline || return 1

  _CW_SCENARIO_CA_DNS_NEW_FP=
  cw_scenario_ca_dns_failure_case \
    "$_cw_cdf_name" pebble pebble "$_cw_cdf_run_baseline" a b || return 1
  [ -n "$_CW_SCENARIO_CA_DNS_NEW_FP" ] || return 1
  _cw_cdf_run_after_pebble=$_CW_SCENARIO_CA_DNS_NEW_FP

  _CW_SCENARIO_CA_DNS_NEW_FP=
  cw_scenario_ca_dns_failure_case \
    "$_cw_cdf_name" challtestsrv challtestsrv \
    "$_cw_cdf_run_after_pebble" c b || return 1
  [ -n "$_CW_SCENARIO_CA_DNS_NEW_FP" ] || return 1
  _cw_cdf_run_after_challtestsrv=$_CW_SCENARIO_CA_DNS_NEW_FP

  _cw_cdf_extra=$(jq -n \
    --arg baseline "$_cw_cdf_run_baseline" \
    --arg after_pebble "$_cw_cdf_run_after_pebble" \
    --arg after_challtestsrv "$_cw_cdf_run_after_challtestsrv" \
    '{baseline_sha256: $baseline,
      after_pebble_recovery_sha256: $after_pebble,
      after_challtestsrv_recovery_sha256: $after_challtestsrv,
      failed_cycles: [
        "ca-dns-failure-pebble-attempt",
        "ca-dns-failure-challtestsrv-attempt"
      ],
      recovery_cycles: [
        "ca-dns-failure-pebble-recovery",
        "ca-dns-failure-challtestsrv-recovery"
      ],
      failure_nodes: {pebble: "a", challtestsrv: "c"},
      recovery_node: "b",
      private_key_scan: "security/private-key-scan.txt"}')
  _cw_scenario_cdf_extra=$_cw_cdf_extra
  return 0
}

cw_scenario_ca_dns_failure() {
  _cw_scenario_cdf_extra='{}'
  _cw_scenario_cdf_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_scenario_cdf_started_epoch=$(date +%s)
  _cw_scenario_cdf_timeout=${CW_E2E_FEATURE_TIMEOUT_SECONDS:-600}
  rm -f "$CW_E2E_RUN_DIR/scenarios/ca-dns-failure/result.json" \
    "$CW_E2E_RUN_DIR/features/ca-dns-failure.json"
  _cw_scenario_cdf_rc=0
  cw_scenario_ca_dns_failure_run || _cw_scenario_cdf_rc=$?
  _cw_scenario_cdf_result=failure
  [ "$_cw_scenario_cdf_rc" -eq 0 ] && _cw_scenario_cdf_result=success
  cw_scenario_result ca-dns-failure \
    "$_cw_scenario_cdf_result" "$_cw_scenario_cdf_extra" \
    "$_cw_scenario_cdf_started_at" "$_cw_scenario_cdf_started_epoch" \
    "$_cw_scenario_cdf_timeout" || true
  return "$_cw_scenario_cdf_rc"
}
