#!/bin/sh
# Nightly/manual: one APISIX failure, surviving-Node write, APISIX recovery,
# and all-APISIX restart with no unnecessary issuance.
# Uses only external Compose faults and read-only observations.

cw_scenario_apisix_failure_run() {
  _cw_af_name=apisix-failure
  _cw_af_sni=alpha.certwarden.test
  _cw_af_dir=$(cw_scenario_path "$_cw_af_name")
  cw_scenario_init "$_cw_af_name" || return 1
  cw_scenario_restore_services "$_cw_af_name" initial || return 1
  cw_scenario_ensure_base "$_cw_af_name" "$_cw_af_sni" || return 1

  _cw_af_baseline=$(cw_scenario_wait_converged \
    "$_cw_af_name" baseline "$_cw_af_sni" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT") || return 1
  cw_scenario_record_serving_all "$_cw_af_name" baseline "$_cw_af_sni" ||
    return 1
  cw_scenario_state "$_cw_af_name" baseline || return 1
  cw_scenario_record_dependencies "$_cw_af_name" baseline || return 1

  # One APISIX stops. The other two must keep serving the same Certificate.
  _cw_af_started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_af_rc=0
  cw_run_logged append "scenarios/$_cw_af_name/compose-faults.log" \
    "$_cw_af_dir/compose-faults.log" cw_compose stop apisix2 ||
    _cw_af_rc=$?
  cw_scenario_fault "$_cw_af_name" stop apisix2 "$_cw_af_rc" \
    "$_cw_af_started" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  [ "$_cw_af_rc" -eq 0 ] || return 1
  cw_scenario_record_dependencies "$_cw_af_name" apisix2-stopped || return 1
  cw_scenario_wait_converged_ports \
    "$_cw_af_name" apisix2-stopped "$_cw_af_sni" "$_cw_af_baseline" \
    "$CW_E2E_APISIX1_SSL_PORT" "$CW_E2E_APISIX3_SSL_PORT" || return 1
  cw_scenario_record_serving "$_cw_af_name" apisix2-stopped 1 \
    "$CW_E2E_APISIX1_SSL_PORT" "$_cw_af_sni" || return 1
  cw_scenario_record_serving "$_cw_af_name" apisix2-stopped 2 \
    "$CW_E2E_APISIX2_SSL_PORT" "$_cw_af_sni" || true
  cw_scenario_assert_not_serving \
    "$_cw_af_name" apisix2-stopped 2 || return 1
  cw_scenario_record_serving "$_cw_af_name" apisix2-stopped 3 \
    "$CW_E2E_APISIX3_SSL_PORT" "$_cw_af_sni" || return 1
  cw_scenario_assert_serving_nodes \
    "$_cw_af_name" apisix2-stopped "$_cw_af_baseline" 1 3 || return 1

  # A write-required Cycle from a surviving Node must renew and publish.
  cw_cluster_cycle a apisix-failure-write \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=30 || return 1
  cw_assert_no_cloudflare \
    "$CW_E2E_RUN_DIR/cycles/apisix-failure-write.log" || return 1
  cw_scenario_wait_changed_ports \
    "$_cw_af_name" survivor-write "$_cw_af_sni" "$_cw_af_baseline" \
    "$CW_E2E_APISIX1_SSL_PORT" "$CW_E2E_APISIX3_SSL_PORT" || return 1
  _cw_af_renewed=$(cw_scenario_serving_fingerprint \
    "$CW_E2E_APISIX1_SSL_PORT" "$_cw_af_sni")
  [ -n "$_cw_af_renewed" ] || {
    cw_fail "surviving APISIX fingerprints are empty after write"
    return 1
  }
  cw_scenario_record_serving "$_cw_af_name" survivor-write 1 \
    "$CW_E2E_APISIX1_SSL_PORT" "$_cw_af_sni" || return 1
  cw_scenario_record_serving "$_cw_af_name" survivor-write 2 \
    "$CW_E2E_APISIX2_SSL_PORT" "$_cw_af_sni" || true
  cw_scenario_assert_not_serving \
    "$_cw_af_name" survivor-write 2 || return 1
  cw_scenario_record_serving "$_cw_af_name" survivor-write 3 \
    "$CW_E2E_APISIX3_SSL_PORT" "$_cw_af_sni" || return 1
  cw_scenario_assert_serving_nodes \
    "$_cw_af_name" survivor-write "$_cw_af_renewed" 1 3 || return 1
  cw_scenario_state "$_cw_af_name" survivor-write || return 1
  cw_assert_lock_clear || return 1

  # The restarted APISIX must catch up to the current SSL resource.
  _cw_af_started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_af_rc=0
  cw_run_logged append "scenarios/$_cw_af_name/compose-faults.log" \
    "$_cw_af_dir/compose-faults.log" cw_compose restart apisix2 ||
    _cw_af_rc=$?
  cw_scenario_fault "$_cw_af_name" restart apisix2 "$_cw_af_rc" \
    "$_cw_af_started" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  [ "$_cw_af_rc" -eq 0 ] || return 1
  cw_wait_for "APISIX 2 Admin after restart" \
    cw_cluster_check_apisix_one "$CW_E2E_APISIX2_ADMIN_PORT" || return 1
  cw_scenario_wait_fingerprint 2 "$CW_E2E_APISIX2_SSL_PORT" \
    "$_cw_af_sni" "$_cw_af_renewed" || return 1
  cw_scenario_record_serving_all \
    "$_cw_af_name" apisix2-restarted "$_cw_af_sni" || return 1
  cw_scenario_assert_serving_all \
    "$_cw_af_name" apisix2-restarted "$_cw_af_renewed" || return 1
  cw_scenario_record_dependencies \
    "$_cw_af_name" apisix2-restarted || return 1
  cw_scenario_state "$_cw_af_name" apisix2-restarted || return 1

  # Restart all APISIXes with etcd volumes intact. The same Certificate must
  # return, and a keep Cycle must prove that no issuance/write is needed.
  _cw_af_started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_af_rc=0
  cw_run_logged append "scenarios/$_cw_af_name/compose-faults.log" \
    "$_cw_af_dir/compose-faults.log" \
    cw_compose restart apisix1 apisix2 apisix3 || _cw_af_rc=$?
  cw_scenario_fault "$_cw_af_name" restart all-apisix "$_cw_af_rc" \
    "$_cw_af_started" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  [ "$_cw_af_rc" -eq 0 ] || return 1
  for _cw_af_admin_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    cw_wait_for "APISIX Admin $_cw_af_admin_port after full restart" \
      cw_cluster_check_apisix_one "$_cw_af_admin_port" || return 1
  done
  cw_scenario_wait_converged_ports \
    "$_cw_af_name" all-apisix-restarted "$_cw_af_sni" "$_cw_af_renewed" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" || return 1
  cw_scenario_record_serving_all \
    "$_cw_af_name" all-apisix-restarted "$_cw_af_sni" || return 1
  cw_scenario_assert_serving_all \
    "$_cw_af_name" all-apisix-restarted "$_cw_af_renewed" || return 1
  cw_scenario_record_dependencies \
    "$_cw_af_name" all-apisix-restarted || return 1
  cw_scenario_state "$_cw_af_name" all-apisix-restarted || return 1
  cw_scenario_keep_cycle \
    "$_cw_af_name" apisix-failure-keep-after-restart b \
    "$_cw_af_dir/state/all-apisix-restarted.json" \
    "$_cw_af_renewed" || return 1
  cw_scenario_assert_unchanged \
    "$_cw_af_dir/state/all-apisix-restarted.json" \
    "$_cw_af_dir/state/apisix-failure-keep-after-restart-after.json" ||
    return 1
  cw_scenario_record_dependencies \
    "$_cw_af_name" keep-after-restart || return 1

  _cw_af_keep_result_file=$_cw_af_dir/state/apisix-failure-keep-after-restart-result.json
  [ -s "$_cw_af_keep_result_file" ] || {
    cw_fail "missing keep-Cycle result evidence"
    return 1
  }
  _cw_af_keep_result=$(cat "$_cw_af_keep_result_file")
  _cw_af_extra=$(jq -n \
    --arg baseline "$_cw_af_baseline" \
    --arg renewed "$_cw_af_renewed" \
    --argjson keep_result "$_cw_af_keep_result" \
    '{baseline_sha256: $baseline, renewed_sha256: $renewed,
      surviving_nodes: [1, 3], stopped_apisix: 2,
      write_cycle: "apisix-failure-write", write_cycle_node: "a",
      keep_cycle: "apisix-failure-keep-after-restart", keep_cycle_node: "b",
      lock_clear: true, keep_cycle_result: $keep_result,
      private_key_scan: "security/private-key-scan.txt"}')
  _cw_scenario_af_extra=$_cw_af_extra
  return 0
}

cw_scenario_apisix_failure() {
  _cw_scenario_af_extra='{}'
  _cw_scenario_af_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_scenario_af_started_epoch=$(date +%s)
  _cw_scenario_af_timeout=${CW_E2E_FEATURE_TIMEOUT_SECONDS:-600}
  rm -f "$CW_E2E_RUN_DIR/scenarios/apisix-failure/result.json" \
    "$CW_E2E_RUN_DIR/features/apisix-failure.json"
  _cw_scenario_af_rc=0
  cw_scenario_apisix_failure_run || _cw_scenario_af_rc=$?
  _cw_scenario_af_result=failure
  [ "$_cw_scenario_af_rc" -eq 0 ] && _cw_scenario_af_result=success
  cw_scenario_result apisix-failure \
    "$_cw_scenario_af_result" "$_cw_scenario_af_extra" \
    "$_cw_scenario_af_started_at" "$_cw_scenario_af_started_epoch" \
    "$_cw_scenario_af_timeout" || true
  return "$_cw_scenario_af_rc"
}
