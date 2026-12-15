#!/bin/sh
# features.sh: extracted from harness.sh.
# Sourced by harness.sh; definitions only.

cw_cluster_cycle() {
  _cw_cluster_cycle_node=$1
  _cw_cluster_cycle_name=$2
  shift 2
  CW_E2E_CERTWARDEN_SERVICE=certwarden-$_cw_cluster_cycle_node
  export CW_E2E_CERTWARDEN_SERVICE
  cw_run_cycle "$_cw_cluster_cycle_name" "$@"
}

cw_feature_cluster_issuance() {
  cw_cluster_cycle a cycle-a-1 || return 1
  cw_assert_no_cloudflare "$CW_E2E_RUN_DIR/cycles/cycle-a-1.log" || return 1
  cw_cluster_assert_converged first alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_issued_copy 1 || return 1
  cw_record_issued 1 || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_assert_lock_clear || return 1
  cw_record_lock
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true
}

cw_feature_cluster_contexts() {
  cw_cluster_fetch_cert "$CW_E2E_APISIX1_SSL_PORT" \
    alpha.certwarden.test "$CW_E2E_TMP/contexts-before.pem" || return 1
  _cw_contexts_before_fp=$(cw_fingerprint \
    "$CW_E2E_TMP/contexts-before.pem") || return 1
  _cw_contexts_before_recorded=$(cw_etcdctl get /certwarden/issued/1 \
    --print-value-only 2> /dev/null | jq -r '.recorded_at // empty') ||
    return 1
  [ -n "$_cw_contexts_before_recorded" ] || {
    cw_fail "issued copy metadata is missing before context Cycles"
    return 1
  }

  cw_cluster_cycle b cycle-b-1 -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || return 1
  cw_cluster_cycle c cycle-c-1 -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || return 1
  cw_assert_no_cloudflare "$CW_E2E_RUN_DIR/cycles/cycle-b-1.log" || return 1
  cw_assert_no_cloudflare "$CW_E2E_RUN_DIR/cycles/cycle-c-1.log" || return 1
  cw_assert_lock_clear || return 1

  cw_cluster_assert_converged contexts alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  _cw_contexts_after_recorded=$(cw_etcdctl get /certwarden/issued/1 \
    --print-value-only 2> /dev/null | jq -r '.recorded_at // empty') ||
    return 1
  [ "$_cw_contexts_after_recorded" = "$_cw_contexts_before_recorded" ] || {
    cw_fail "non-leader context Cycles rewrote the issued copy"
    return 1
  }
  cw_cluster_fetch_cert "$CW_E2E_APISIX1_SSL_PORT" \
    alpha.certwarden.test "$CW_E2E_TMP/contexts-after.pem" || return 1
  _cw_contexts_after_fp=$(cw_fingerprint \
    "$CW_E2E_TMP/contexts-after.pem") || return 1
  [ "$_cw_contexts_after_fp" = "$_cw_contexts_before_fp" ] || {
    cw_fail "non-leader context Cycles changed the serving Certificate"
    return 1
  }
  cw_record_lock
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true
}

cw_feature_cluster_propagation() {
  cw_cluster_assert_converged propagation alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_issued_copy 1 || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_assert_lock_clear || return 1
  cw_record_lock
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true
}

cw_cluster_feature_all() {
  cw_drive_one contention cw_feature_cluster_contention || return 1
  cw_drive_one keep cw_feature_cluster_keep || return 1
  cw_drive_one contexts cw_feature_cluster_contexts || return 1
  cw_drive_one renewal cw_feature_cluster_renewal || return 1
  cw_drive_one propagation cw_feature_cluster_propagation || return 1
  # PR-safe fault check: one etcd member down keeps quorum 2 and serving.
  # Quorum loss and rolling restart stay in the nightly/manual tier.
  cw_drive_one etcd-one-member-down cw_scenario_etcd_one_member_down ||
    return 1
}
