#!/bin/sh
# Issue #20 scenario flows. Sourced by the per-scenario entry scripts after
# cluster/harness.sh and scenarios/lib.sh. External fault injection only.

cw_scenario_assert_all_ssl_fp() {
  _cw_sc_all_fp_id=$1
  _cw_sc_all_fp_expected=$2
  for _cw_sc_all_fp_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_sc_all_fp_actual=$(cw_scenario_ssl_resource_fingerprint \
      "$_cw_sc_all_fp_port" "$_cw_sc_all_fp_id") || return 1
    if [ "$_cw_sc_all_fp_actual" != "$_cw_sc_all_fp_expected" ]; then
      cw_fail "SSL resource $_cw_sc_all_fp_id on Admin port $_cw_sc_all_fp_port serves $_cw_sc_all_fp_actual, expected $_cw_sc_all_fp_expected"
      return 1
    fi
  done
}

cw_scenario_sigterm_active_cycle() {
  _cw_sc_term_scenario=$CW_SCENARIO_NAME
  _cw_sc_term_id=10
  _cw_sc_term_domain=sigterm.certwarden.test
  cw_scenario_cleanup_id "$_cw_sc_term_scenario" "$_cw_sc_term_id" || return 1

  _cw_sc_term_proxy=$(cw_scenario_proxy_start \
    "$_cw_sc_term_scenario" block-get "$CW_E2E_APISIX1_ADMIN_PORT") ||
    return 1
  _cw_sc_term_gateway=$(cw_scenario_host_gateway)
  _cw_sc_term_url=http://$_cw_sc_term_gateway:$_cw_sc_term_proxy/apisix/admin/ssls/$_cw_sc_term_id

  cw_scenario_cycle_start "$_cw_sc_term_scenario" a s20-sigterm-a \
    -e CERTWARDEN_APISIX_ADMIN_URL="$_cw_sc_term_url" \
    -e CERTWARDEN_DOMAINS="$_cw_sc_term_domain" \
    -e CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS=60 \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || return 1
  if ! cw_scenario_wait_lock_held_for "$_cw_sc_term_scenario" s20-sigterm-a 30; then
    cw_scenario_cycle_signal "$_cw_sc_term_scenario" s20-sigterm-a KILL ||
      true
    cw_scenario_cycle_wait "$_cw_sc_term_scenario" s20-sigterm-a 10 || true
    return 1
  fi
  cw_scenario_lock_snapshot "$_cw_sc_term_scenario" held || return 1
  cw_scenario_cycle_signal "$_cw_sc_term_scenario" s20-sigterm-a TERM ||
    return 1
  cw_scenario_proxy_release "$_cw_sc_term_scenario" block-get
  cw_scenario_cycle_wait "$_cw_sc_term_scenario" s20-sigterm-a 30 ||
    return 1
  cw_scenario_expect_cycle_rc s20-sigterm-a 143 || return 1
  cw_scenario_wait_lock_clear 10 || return 1
  cw_scenario_lock_snapshot "$_cw_sc_term_scenario" after-term || return 1
  cw_scenario_proxy_stop "$_cw_sc_term_scenario" block-get

  cw_cluster_cycle b s20-sigterm-b \
    -e CERTWARDEN_APISIX_ADMIN_URL=http://apisix2:9180/apisix/admin/ssls/$_cw_sc_term_id \
    -e CERTWARDEN_DOMAINS="$_cw_sc_term_domain" \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || return 1
  cw_scenario_assert_converged_id s20-sigterm \
    "$_cw_sc_term_domain" "$_cw_sc_term_id" "$_cw_sc_term_domain" || return 1
  cw_scenario20_snapshot_issued "$_cw_sc_term_scenario" \
    "$_cw_sc_term_id" after || return 1
  cw_scenario_record_apisix_id "$_cw_sc_term_scenario" "$_cw_sc_term_id"
  cw_assert_lock_clear || return 1
  cw_scenario_cleanup_id "$_cw_sc_term_scenario" "$_cw_sc_term_id" || return 1
}

cw_scenario_sigkill_lock_lease() {
  _cw_sc_kill_scenario=$CW_SCENARIO_NAME
  _cw_sc_kill_id=11
  _cw_sc_kill_domain=sigkill.certwarden.test
  cw_scenario_cleanup_id "$_cw_sc_kill_scenario" "$_cw_sc_kill_id" || return 1

  _cw_sc_kill_proxy=$(cw_scenario_proxy_start \
    "$_cw_sc_kill_scenario" block-get "$CW_E2E_APISIX1_ADMIN_PORT") ||
    return 1
  _cw_sc_kill_gateway=$(cw_scenario_host_gateway)
  _cw_sc_kill_url=http://$_cw_sc_kill_gateway:$_cw_sc_kill_proxy/apisix/admin/ssls/$_cw_sc_kill_id

  cw_scenario_cycle_start "$_cw_sc_kill_scenario" a s20-sigkill-a \
    -e CERTWARDEN_APISIX_ADMIN_URL="$_cw_sc_kill_url" \
    -e CERTWARDEN_DOMAINS="$_cw_sc_kill_domain" \
    -e CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS=60 \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || return 1
  if ! cw_scenario_wait_lock_held_for "$_cw_sc_kill_scenario" s20-sigkill-a 30; then
    cw_scenario_cycle_signal "$_cw_sc_kill_scenario" s20-sigkill-a KILL ||
      true
    cw_scenario_cycle_wait "$_cw_sc_kill_scenario" s20-sigkill-a 10 || true
    return 1
  fi
  cw_scenario_lock_snapshot "$_cw_sc_kill_scenario" before || return 1
  cw_scenario_cycle_signal "$_cw_sc_kill_scenario" s20-sigkill-a KILL ||
    return 1
  cw_scenario_cycle_wait "$_cw_sc_kill_scenario" s20-sigkill-a 30 ||
    return 1
  cw_scenario_expect_cycle_rc s20-sigkill-a 137 || return 1
  cw_scenario_lock_snapshot "$_cw_sc_kill_scenario" after-kill || return 1
  jq -e '.state == "held" and .lease > 0' \
    "$(cw_scenario_dir "$_cw_sc_kill_scenario")/lock-after-kill.json" \
    > /dev/null || {
      cw_fail "SIGKILL did not leave a held lock lease"
      return 1
    }
  cw_scenario_proxy_stop "$_cw_sc_kill_scenario" block-get

  _cw_sc_kill_blocked_rc=0
  cw_cluster_cycle b s20-sigkill-b \
    -e CERTWARDEN_APISIX_ADMIN_URL=http://apisix2:9180/apisix/admin/ssls/$_cw_sc_kill_id \
    -e CERTWARDEN_DOMAINS="$_cw_sc_kill_domain" \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || _cw_sc_kill_blocked_rc=$?
  [ "$_cw_sc_kill_blocked_rc" -eq 0 ] || {
    cw_fail "non-leader Cycle while lease survived exited $_cw_sc_kill_blocked_rc"
    return 1
  }
  grep -q '점유' "$CW_E2E_RUN_DIR/cycles/s20-sigkill-b.log" || {
    cw_fail "non-leader Cycle did not report 점유"
    return 1
  }
  cw_scenario_assert_no_issued "$_cw_sc_kill_id" || return 1
  cw_scenario_assert_ssl_absent "$_cw_sc_kill_id" || return 1
  cw_scenario_lock_snapshot "$_cw_sc_kill_scenario" blocked-node || return 1

  cw_scenario_revoke_lock_lease "$_cw_sc_kill_scenario" before || return 1
  cw_assert_lock_clear || return 1

  cw_cluster_cycle b s20-sigkill-b-after \
    -e CERTWARDEN_APISIX_ADMIN_URL=http://apisix2:9180/apisix/admin/ssls/$_cw_sc_kill_id \
    -e CERTWARDEN_DOMAINS="$_cw_sc_kill_domain" \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || return 1
  cw_scenario_assert_converged_id s20-sigkill \
    "$_cw_sc_kill_domain" "$_cw_sc_kill_id" "$_cw_sc_kill_domain" || return 1
  cw_scenario20_snapshot_issued "$_cw_sc_kill_scenario" \
    "$_cw_sc_kill_id" after || return 1
  cw_scenario_record_apisix_id "$_cw_sc_kill_scenario" "$_cw_sc_kill_id"
  cw_assert_lock_clear || return 1
  cw_scenario_cleanup_id "$_cw_sc_kill_scenario" "$_cw_sc_kill_id" || return 1
}

cw_scenario_cross_node_deploy_recovery() {
  _cw_sc_cross_scenario=$CW_SCENARIO_NAME
  _cw_sc_cross_id=12
  _cw_sc_cross_domain=cross.certwarden.test
  cw_scenario_cleanup_id "$_cw_sc_cross_scenario" "$_cw_sc_cross_id" ||
    return 1

  _cw_sc_cross_proxy=$(cw_scenario_proxy_start \
    "$_cw_sc_cross_scenario" block-put "$CW_E2E_APISIX1_ADMIN_PORT") ||
    return 1
  _cw_sc_cross_gateway=$(cw_scenario_host_gateway)
  _cw_sc_cross_url=http://$_cw_sc_cross_gateway:$_cw_sc_cross_proxy/apisix/admin/ssls/$_cw_sc_cross_id

  cw_scenario_cycle_start "$_cw_sc_cross_scenario" a s20-cross-a \
    -e CERTWARDEN_APISIX_ADMIN_URL="$_cw_sc_cross_url" \
    -e CERTWARDEN_DOMAINS="$_cw_sc_cross_domain" \
    -e CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS=60 \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || return 1
  if ! cw_scenario_wait_lock_held_for \
    "$_cw_sc_cross_scenario" s20-cross-a 30; then
    cw_scenario_cycle_signal "$_cw_sc_cross_scenario" s20-cross-a KILL ||
      true
    cw_scenario_cycle_wait "$_cw_sc_cross_scenario" s20-cross-a 10 || true
    return 1
  fi
  if ! cw_scenario_wait_issued "$_cw_sc_cross_id" 120; then
    cw_scenario_cycle_signal "$_cw_sc_cross_scenario" s20-cross-a KILL ||
      true
    cw_scenario_cycle_wait "$_cw_sc_cross_scenario" s20-cross-a 10 || true
    return 1
  fi
  cw_scenario20_snapshot_issued "$_cw_sc_cross_scenario" \
    "$_cw_sc_cross_id" before || return 1
  cw_scenario_assert_ssl_absent "$_cw_sc_cross_id" || return 1
  cw_scenario_cycle_running "$_cw_sc_cross_scenario" s20-cross-a || {
    cw_fail "Cycle exited before it could be interrupted"
    return 1
  }
  cw_scenario_cycle_signal "$_cw_sc_cross_scenario" s20-cross-a TERM ||
    return 1
  cw_scenario_proxy_release "$_cw_sc_cross_scenario" block-put
  cw_scenario_cycle_wait "$_cw_sc_cross_scenario" s20-cross-a 30 ||
    return 1
  cw_scenario_expect_cycle_rc s20-cross-a 143 || return 1
  cw_scenario_wait_lock_clear 10 || return 1
  cw_scenario_lock_snapshot "$_cw_sc_cross_scenario" after-term || return 1
  cw_scenario_proxy_stop "$_cw_sc_cross_scenario" block-put

  cw_compose pause pebble challtestsrv > /dev/null 2>&1 || return 1
  _cw_sc_cross_recovery_rc=0
  cw_cluster_cycle b s20-cross-b \
    -e CERTWARDEN_APISIX_ADMIN_URL=http://apisix2:9180/apisix/admin/ssls/$_cw_sc_cross_id \
    -e CERTWARDEN_DOMAINS="$_cw_sc_cross_domain" \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || _cw_sc_cross_recovery_rc=$?
  cw_compose unpause pebble challtestsrv > /dev/null 2>&1 || true
  cw_wait_for Pebble cw_check_pebble || return 1
  cw_wait_for challtestsrv cw_check_challtestsrv || return 1
  [ "$_cw_sc_cross_recovery_rc" -eq 0 ] || {
    cw_fail "deploy-only recovery Cycle exited $_cw_sc_cross_recovery_rc"
    return 1
  }
  cw_scenario_assert_converged_id s20-cross \
    "$_cw_sc_cross_domain" "$_cw_sc_cross_id" "$_cw_sc_cross_domain" ||
    return 1
  cw_scenario20_snapshot_issued "$_cw_sc_cross_scenario" \
    "$_cw_sc_cross_id" after || return 1
  cw_scenario20_assert_issued_unchanged \
    "$(cw_scenario_dir "$_cw_sc_cross_scenario")/issued-before.json" \
    "$(cw_scenario_dir "$_cw_sc_cross_scenario")/issued-after.json" ||
    return 1
  cw_scenario_record_apisix_id "$_cw_sc_cross_scenario" \
    "$_cw_sc_cross_id"
  cw_assert_lock_clear || return 1
  cw_scenario_cleanup_id "$_cw_sc_cross_scenario" "$_cw_sc_cross_id" ||
    return 1
}

cw_scenario_pre_issued_failure() {
  _cw_sc_pre_scenario=$CW_SCENARIO_NAME
  _cw_sc_pre_id=13
  _cw_sc_pre_domain=preissued.certwarden.test
  cw_scenario_cleanup_id "$_cw_sc_pre_scenario" "$_cw_sc_pre_id" || return 1

  cw_cluster_cycle a s20-pre-base \
    -e CERTWARDEN_APISIX_ADMIN_URL=http://apisix1:9180/apisix/admin/ssls/$_cw_sc_pre_id \
    -e CERTWARDEN_DOMAINS="$_cw_sc_pre_domain" \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || return 1
  cw_scenario_wait_issued "$_cw_sc_pre_id" 30 || return 1
  cw_scenario_assert_converged_id s20-pre-base \
    "$_cw_sc_pre_domain" "$_cw_sc_pre_id" "$_cw_sc_pre_domain" || return 1
  cw_scenario20_snapshot_issued "$_cw_sc_pre_scenario" \
    "$_cw_sc_pre_id" before || return 1
  _cw_sc_pre_fp_before=$(cw_scenario_ssl_resource_fingerprint \
    "$CW_E2E_APISIX1_ADMIN_PORT" "$_cw_sc_pre_id") || return 1
  [ -n "$_cw_sc_pre_fp_before" ] || return 1

  cw_compose pause pebble > /dev/null 2>&1 || return 1
  _cw_sc_pre_fail_rc=0
  cw_cluster_cycle c s20-pre-fail \
    -e CERTWARDEN_APISIX_ADMIN_URL=http://apisix3:9180/apisix/admin/ssls/$_cw_sc_pre_id \
    -e CERTWARDEN_DOMAINS="$_cw_sc_pre_domain" \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=30 || _cw_sc_pre_fail_rc=$?
  cw_compose unpause pebble > /dev/null 2>&1 || true
  cw_wait_for Pebble cw_check_pebble || return 1
  [ "$_cw_sc_pre_fail_rc" -ne 0 ] || {
    cw_fail "CA-failure Cycle unexpectedly succeeded"
    return 1
  }

  cw_scenario20_snapshot_issued "$_cw_sc_pre_scenario" \
    "$_cw_sc_pre_id" after || return 1
  cw_scenario20_assert_issued_unchanged \
    "$(cw_scenario_dir "$_cw_sc_pre_scenario")/issued-before.json" \
    "$(cw_scenario_dir "$_cw_sc_pre_scenario")/issued-after.json" ||
    return 1
  _cw_sc_pre_fp_after=$(cw_scenario_ssl_resource_fingerprint \
    "$CW_E2E_APISIX1_ADMIN_PORT" "$_cw_sc_pre_id") || return 1
  [ "$_cw_sc_pre_fp_after" = "$_cw_sc_pre_fp_before" ] || {
    cw_fail "SSL resource changed after pre-issued-copy failure"
    return 1
  }
  cw_scenario_assert_all_ssl_fp "$_cw_sc_pre_id" "$_cw_sc_pre_fp_before" ||
    return 1
  cw_scenario_record_apisix_id "$_cw_sc_pre_scenario" "$_cw_sc_pre_id"
  cw_assert_lock_clear || return 1
  cw_scenario_cleanup_id "$_cw_sc_pre_scenario" "$_cw_sc_pre_id" || return 1
}

cw_scenario_post_apisix_pre_lock_release() {
  _cw_sc_post_scenario=$CW_SCENARIO_NAME
  _cw_sc_post_id=14
  _cw_sc_post_domain=postapisix.certwarden.test
  cw_scenario_cleanup_id "$_cw_sc_post_scenario" "$_cw_sc_post_id" ||
    return 1

  _cw_sc_post_proxy=$(cw_scenario_proxy_start \
    "$_cw_sc_post_scenario" hold-response \
    "$CW_E2E_APISIX1_ADMIN_PORT") || return 1
  _cw_sc_post_gateway=$(cw_scenario_host_gateway)
  _cw_sc_post_url=http://$_cw_sc_post_gateway:$_cw_sc_post_proxy/apisix/admin/ssls/$_cw_sc_post_id

  cw_scenario_cycle_start "$_cw_sc_post_scenario" a s20-post-a \
    -e CERTWARDEN_APISIX_ADMIN_URL="$_cw_sc_post_url" \
    -e CERTWARDEN_DOMAINS="$_cw_sc_post_domain" \
    -e CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS=60 \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || return 1
  if ! cw_scenario_wait_lock_held_for \
    "$_cw_sc_post_scenario" s20-post-a 30; then
    cw_scenario_cycle_signal "$_cw_sc_post_scenario" s20-post-a KILL ||
      true
    cw_scenario_cycle_wait "$_cw_sc_post_scenario" s20-post-a 10 || true
    return 1
  fi
  if ! cw_scenario_wait_ssl "$_cw_sc_post_id" \
    "$CW_E2E_APISIX1_ADMIN_PORT" 120 > \
    "$(cw_scenario_dir "$_cw_sc_post_scenario")/written-fingerprint.txt"
  then
    cw_scenario_cycle_signal "$_cw_sc_post_scenario" s20-post-a KILL ||
      true
    cw_scenario_cycle_wait "$_cw_sc_post_scenario" s20-post-a 10 || true
    return 1
  fi
  _cw_sc_post_written_fp=$(cat \
    "$(cw_scenario_dir "$_cw_sc_post_scenario")/written-fingerprint.txt")
  [ -n "$_cw_sc_post_written_fp" ] || return 1
  cw_scenario20_snapshot_issued "$_cw_sc_post_scenario" \
    "$_cw_sc_post_id" before || return 1
  if ! cw_scenario_cycle_running "$_cw_sc_post_scenario" s20-post-a; then
    cw_fail "Cycle exited before the post-APISIX-write kill window"
    return 1
  fi
  cw_scenario_cycle_signal "$_cw_sc_post_scenario" s20-post-a KILL ||
    return 1
  cw_scenario_cycle_wait "$_cw_sc_post_scenario" s20-post-a 30 || return 1
  cw_scenario_expect_cycle_rc s20-post-a 137 || return 1
  cw_scenario_lock_snapshot "$_cw_sc_post_scenario" after-kill || return 1
  jq -e '.state == "held" and .lease > 0' \
    "$(cw_scenario_dir "$_cw_sc_post_scenario")/lock-after-kill.json" \
    > /dev/null || {
      cw_fail "post-write SIGKILL did not leave a held lock lease"
      return 1
    }
  cw_scenario_proxy_stop "$_cw_sc_post_scenario" hold-response

  # The APISIX write was applied before the kill even though the Cycle never
  # saw the response. All three serving points must already show it.
  _cw_sc_post_i=0
  while [ "$_cw_sc_post_i" -lt 50 ]; do
    if cw_scenario_assert_all_ssl_fp "$_cw_sc_post_id" \
      "$_cw_sc_post_written_fp" > /dev/null 2>&1; then
      break
    fi
    _cw_sc_post_i=$((_cw_sc_post_i + 1))
    sleep 0.2
  done
  cw_scenario_assert_all_ssl_fp "$_cw_sc_post_id" \
    "$_cw_sc_post_written_fp" || return 1

  cw_scenario_revoke_lock_lease "$_cw_sc_post_scenario" after-kill ||
    return 1
  cw_assert_lock_clear || return 1

  cw_cluster_cycle b s20-post-b \
    -e CERTWARDEN_APISIX_ADMIN_URL=http://apisix2:9180/apisix/admin/ssls/$_cw_sc_post_id \
    -e CERTWARDEN_DOMAINS="$_cw_sc_post_domain" \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 || return 1
  cw_scenario_assert_converged_id s20-post \
    "$_cw_sc_post_domain" "$_cw_sc_post_id" "$_cw_sc_post_domain" ||
    return 1
  _cw_sc_post_fp_after=$(cw_scenario_ssl_resource_fingerprint \
    "$CW_E2E_APISIX1_ADMIN_PORT" "$_cw_sc_post_id") || return 1
  [ "$_cw_sc_post_fp_after" = "$_cw_sc_post_written_fp" ] || {
    cw_fail "recovery Cycle replaced the APISIX Certificate"
    return 1
  }
  cw_scenario20_snapshot_issued "$_cw_sc_post_scenario" \
    "$_cw_sc_post_id" after || return 1
  cw_scenario20_assert_issued_unchanged \
    "$(cw_scenario_dir "$_cw_sc_post_scenario")/issued-before.json" \
    "$(cw_scenario_dir "$_cw_sc_post_scenario")/issued-after.json" ||
    return 1
  cw_scenario_record_apisix_id "$_cw_sc_post_scenario" "$_cw_sc_post_id"
  cw_assert_lock_clear || return 1
  cw_scenario_cleanup_id "$_cw_sc_post_scenario" "$_cw_sc_post_id" ||
    return 1
}
