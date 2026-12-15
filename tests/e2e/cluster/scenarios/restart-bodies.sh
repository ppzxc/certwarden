#!/bin/sh
# restart-bodies.sh: extracted from restart-matrix.sh.
# Sourced by restart-matrix.sh; definitions only.

cw_scenario_restart_process_body() {
  _cw_restart_process_name=$1
  _cw_restart_process_dir=$(cw_scenario_path \
    "$_cw_restart_process_name")
  cw_scenario_ensure_base "$_cw_restart_process_name" || return 1
  cw_scenario_event "$_cw_restart_process_name" restart \
    'docker compose restart etcd1 etcd2 etcd3 apisix1 apisix2 apisix3'
  cw_scenario_restart_snapshot \
    "$_cw_restart_process_name" before || return 1
  _cw_restart_process_before=$_cw_restart_process_dir/before/snapshot.json
  _cw_restart_process_fp=$(jq -er '.serving.first' \
    "$_cw_restart_process_before") || return 1

  _cw_restart_process_log=$_cw_restart_process_dir/restart.log
  _cw_restart_process_rc=0
  cw_run_logged overwrite "scenarios/$_cw_restart_process_name/restart.log" \
    "$_cw_restart_process_log" cw_compose restart etcd1 etcd2 etcd3 ||
    _cw_restart_process_rc=$?
  cat "$_cw_restart_process_log"
  if [ "$_cw_restart_process_rc" -eq 0 ]; then
    for _cw_restart_process_etcd in \
      "etcd1:$CW_E2E_ETCD1_PORT" \
      "etcd2:$CW_E2E_ETCD2_PORT" \
      "etcd3:$CW_E2E_ETCD3_PORT"
    do
      _cw_restart_process_etcd_name=${_cw_restart_process_etcd%%:*}
      _cw_restart_process_etcd_port=${_cw_restart_process_etcd#*:}
      cw_wait_for "$_cw_restart_process_etcd_name" \
        cw_cluster_etcd_health_port \
        "$_cw_restart_process_etcd_port" || _cw_restart_process_rc=$?
    done
  fi
  if [ "$_cw_restart_process_rc" -eq 0 ]; then
    cw_wait_for 'etcd quorum' cw_cluster_check_quorum ||
      _cw_restart_process_rc=$?
  fi
  if [ "$_cw_restart_process_rc" -eq 0 ]; then
    cw_run_logged append "scenarios/$_cw_restart_process_name/restart.log" \
      "$_cw_restart_process_log" \
      cw_compose restart apisix1 apisix2 apisix3 || _cw_restart_process_rc=$?
    cat "$_cw_restart_process_log"
  fi
  if [ "$_cw_restart_process_rc" -eq 0 ]; then
    for _cw_restart_process_apisix_port in \
      "$CW_E2E_APISIX1_ADMIN_PORT" \
      "$CW_E2E_APISIX2_ADMIN_PORT" \
      "$CW_E2E_APISIX3_ADMIN_PORT"
    do
      cw_wait_for "APISIX Admin $_cw_restart_process_apisix_port" \
        cw_cluster_check_apisix_one \
        "$_cw_restart_process_apisix_port" || _cw_restart_process_rc=$?
    done
  fi
  [ "$_cw_restart_process_rc" -eq 0 ] || return 1

  cw_scenario_wait_converged \
    "$_cw_restart_process_name" after-restart \
    alpha.certwarden.test \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" || return 1
  cw_cluster_assert_converged \
    "$_cw_restart_process_name-restart" \
    alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_scenario_restart_snapshot \
    "$_cw_restart_process_name" after || return 1
  _cw_restart_process_after=$_cw_restart_process_dir/after/snapshot.json

  _cw_restart_process_preserved=false
  if cw_scenario_restart_assert_preserved \
    "$_cw_restart_process_before" "$_cw_restart_process_after"; then
    _cw_restart_process_preserved=true
  fi
  _cw_restart_process_ids=false
  if cw_scenario_restart_assert_containers_unchanged \
    "$_cw_restart_process_before" "$_cw_restart_process_after"; then
    _cw_restart_process_ids=true
  fi
  _cw_restart_process_volumes=false
  if cw_scenario_restart_assert_volumes_preserved \
    "$_cw_restart_process_before" "$_cw_restart_process_after"; then
    _cw_restart_process_volumes=true
  fi
  _cw_restart_process_keep_rc=0
  cw_scenario_restart_keep \
    "$_cw_restart_process_name" b "$_cw_restart_process_fp" ||
    _cw_restart_process_keep_rc=$?
  _cw_restart_process_quorum=false
  if cw_cluster_check_quorum; then
    _cw_restart_process_quorum=true
  fi
  _cw_restart_process_lock=false
  if cw_assert_lock_clear; then
    _cw_restart_process_lock=true
  fi
  cw_record_lock
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true

  _cw_restart_process_renew_rc=0
  _cw_restart_process_renew_fp=
  _cw_restart_process_renew_fp=$(cw_scenario_restart_renew \
    "$_cw_restart_process_name" b "$_cw_restart_process_fp") ||
    _cw_restart_process_renew_rc=$?

  jq -n \
    --argjson restart_rc "$_cw_restart_process_rc" \
    --argjson container_ids_unchanged "$_cw_restart_process_ids" \
    --argjson volumes_preserved "$_cw_restart_process_volumes" \
    --argjson state_preserved "$_cw_restart_process_preserved" \
    --argjson keep_cycle_rc "$_cw_restart_process_keep_rc" \
    --argjson renewal_rc "$_cw_restart_process_renew_rc" \
    --arg renewed_fingerprint "$_cw_restart_process_renew_fp" \
    --argjson quorum_restored "$_cw_restart_process_quorum" \
    --argjson lock_clear "$_cw_restart_process_lock" \
    --arg before "$_cw_restart_process_fp" \
    '{restart_rc: $restart_rc,
      container_ids_unchanged: $container_ids_unchanged,
      volumes_preserved: $volumes_preserved,
      state_preserved: $state_preserved,
      keep_cycle_rc: $keep_cycle_rc,
      renewal_rc: $renewal_rc,
      renewed_fingerprint: $renewed_fingerprint,
      quorum_restored: $quorum_restored,
      lock_clear: $lock_clear,
      serving_sha256: $before}' \
    > "$_cw_restart_process_dir/details.json"

  [ "$_cw_restart_process_rc" -eq 0 ] &&
    [ "$_cw_restart_process_ids" = true ] &&
    [ "$_cw_restart_process_volumes" = true ] &&
    [ "$_cw_restart_process_preserved" = true ] &&
    [ "$_cw_restart_process_keep_rc" -eq 0 ] &&
    [ "$_cw_restart_process_renew_rc" -eq 0 ] &&
    [ -n "$_cw_restart_process_renew_fp" ] &&
    [ "$_cw_restart_process_quorum" = true ] &&
    [ "$_cw_restart_process_lock" = true ]
}

cw_scenario_recreate_preserve_body() {
  _cw_restart_recreate_name=$1
  _cw_restart_recreate_dir=$(cw_scenario_path \
    "$_cw_restart_recreate_name")
  cw_scenario_ensure_base "$_cw_restart_recreate_name" || return 1
  cw_scenario_event "$_cw_restart_recreate_name" recreate \
    'docker compose up -d --force-recreate etcd1 etcd2 etcd3 apisix1 apisix2 apisix3'
  cw_scenario_restart_snapshot \
    "$_cw_restart_recreate_name" before || return 1
  _cw_restart_recreate_before=$_cw_restart_recreate_dir/before/snapshot.json
  _cw_restart_recreate_fp=$(jq -er '.serving.first' \
    "$_cw_restart_recreate_before") || return 1

  _cw_restart_recreate_log=$_cw_restart_recreate_dir/recreate.log
  _cw_restart_recreate_rc=0
  cw_run_logged overwrite "scenarios/$_cw_restart_recreate_name/recreate.log" \
    "$_cw_restart_recreate_log" \
    cw_compose up -d --force-recreate etcd1 etcd2 etcd3 ||
    _cw_restart_recreate_rc=$?
  cat "$_cw_restart_recreate_log"
  if [ "$_cw_restart_recreate_rc" -eq 0 ]; then
    for _cw_restart_recreate_etcd in \
      "etcd1:$CW_E2E_ETCD1_PORT" \
      "etcd2:$CW_E2E_ETCD2_PORT" \
      "etcd3:$CW_E2E_ETCD3_PORT"
    do
      _cw_restart_recreate_etcd_name=${_cw_restart_recreate_etcd%%:*}
      _cw_restart_recreate_etcd_port=${_cw_restart_recreate_etcd#*:}
      cw_wait_for "$_cw_restart_recreate_etcd_name" \
        cw_cluster_etcd_health_port \
        "$_cw_restart_recreate_etcd_port" || _cw_restart_recreate_rc=$?
    done
  fi
  if [ "$_cw_restart_recreate_rc" -eq 0 ]; then
    cw_wait_for 'etcd quorum' cw_cluster_check_quorum ||
      _cw_restart_recreate_rc=$?
  fi
  if [ "$_cw_restart_recreate_rc" -eq 0 ]; then
    cw_run_logged append "scenarios/$_cw_restart_recreate_name/recreate.log" \
      "$_cw_restart_recreate_log" \
      cw_compose up -d --force-recreate apisix1 apisix2 apisix3 ||
      _cw_restart_recreate_rc=$?
    cat "$_cw_restart_recreate_log"
  fi
  if [ "$_cw_restart_recreate_rc" -eq 0 ]; then
    for _cw_restart_recreate_apisix_port in \
      "$CW_E2E_APISIX1_ADMIN_PORT" \
      "$CW_E2E_APISIX2_ADMIN_PORT" \
      "$CW_E2E_APISIX3_ADMIN_PORT"
    do
      cw_wait_for "APISIX Admin $_cw_restart_recreate_apisix_port" \
        cw_cluster_check_apisix_one \
        "$_cw_restart_recreate_apisix_port" || _cw_restart_recreate_rc=$?
    done
  fi
  [ "$_cw_restart_recreate_rc" -eq 0 ] || return 1

  cw_scenario_wait_converged \
    "$_cw_restart_recreate_name" after-recreate \
    alpha.certwarden.test \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" || return 1
  cw_cluster_assert_converged \
    "$_cw_restart_recreate_name-recreate" \
    alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_scenario_restart_snapshot \
    "$_cw_restart_recreate_name" after || return 1
  _cw_restart_recreate_after=$_cw_restart_recreate_dir/after/snapshot.json

  _cw_restart_recreate_preserved=false
  if cw_scenario_restart_assert_preserved \
    "$_cw_restart_recreate_before" "$_cw_restart_recreate_after"; then
    _cw_restart_recreate_preserved=true
  fi
  _cw_restart_recreate_ids=false
  if cw_scenario_restart_assert_containers_replaced \
    "$_cw_restart_recreate_before" "$_cw_restart_recreate_after"; then
    _cw_restart_recreate_ids=true
  fi
  _cw_restart_recreate_volumes=false
  if cw_scenario_restart_assert_volumes_preserved \
    "$_cw_restart_recreate_before" "$_cw_restart_recreate_after"; then
    _cw_restart_recreate_volumes=true
  fi
  _cw_restart_recreate_keep_rc=0
  cw_scenario_restart_keep \
    "$_cw_restart_recreate_name" b "$_cw_restart_recreate_fp" ||
    _cw_restart_recreate_keep_rc=$?
  _cw_restart_recreate_quorum=false
  if cw_cluster_check_quorum; then
    _cw_restart_recreate_quorum=true
  fi
  _cw_restart_recreate_lock=false
  if cw_assert_lock_clear; then
    _cw_restart_recreate_lock=true
  fi
  cw_record_lock
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true

  _cw_restart_recreate_renew_rc=0
  _cw_restart_recreate_renew_fp=
  _cw_restart_recreate_renew_fp=$(cw_scenario_restart_renew \
    "$_cw_restart_recreate_name" b "$_cw_restart_recreate_fp") ||
    _cw_restart_recreate_renew_rc=$?

  jq -n \
    --argjson recreate_rc "$_cw_restart_recreate_rc" \
    --argjson container_ids_changed "$_cw_restart_recreate_ids" \
    --argjson volumes_preserved "$_cw_restart_recreate_volumes" \
    --argjson state_preserved "$_cw_restart_recreate_preserved" \
    --argjson keep_cycle_rc "$_cw_restart_recreate_keep_rc" \
    --argjson renewal_rc "$_cw_restart_recreate_renew_rc" \
    --arg renewed_fingerprint "$_cw_restart_recreate_renew_fp" \
    --argjson quorum_restored "$_cw_restart_recreate_quorum" \
    --argjson lock_clear "$_cw_restart_recreate_lock" \
    --arg before "$_cw_restart_recreate_fp" \
    '{recreate_rc: $recreate_rc,
      container_ids_changed: $container_ids_changed,
      volumes_preserved: $volumes_preserved,
      state_preserved: $state_preserved,
      keep_cycle_rc: $keep_cycle_rc,
      renewal_rc: $renewal_rc,
      renewed_fingerprint: $renewed_fingerprint,
      quorum_restored: $quorum_restored,
      lock_clear: $lock_clear,
      serving_sha256: $before}' \
    > "$_cw_restart_recreate_dir/details.json"

  [ "$_cw_restart_recreate_rc" -eq 0 ] &&
    [ "$_cw_restart_recreate_ids" = true ] &&
    [ "$_cw_restart_recreate_volumes" = true ] &&
    [ "$_cw_restart_recreate_preserved" = true ] &&
    [ "$_cw_restart_recreate_keep_rc" -eq 0 ] &&
    [ "$_cw_restart_recreate_renew_rc" -eq 0 ] &&
    [ -n "$_cw_restart_recreate_renew_fp" ] &&
    [ "$_cw_restart_recreate_quorum" = true ] &&
    [ "$_cw_restart_recreate_lock" = true ]
}

cw_scenario_reinit_volumes_body() {
  _cw_restart_reinit_name=$1
  _cw_restart_reinit_dir=$(cw_scenario_path "$_cw_restart_reinit_name")
  cw_scenario_ensure_base "$_cw_restart_reinit_name" || return 1
  cw_scenario_event "$_cw_restart_reinit_name" reinitialize \
    'docker compose down -v --remove-orphans, then a fresh first issuance'
  cw_scenario_restart_snapshot \
    "$_cw_restart_reinit_name" before || return 1
  _cw_restart_reinit_before=$_cw_restart_reinit_dir/before/snapshot.json
  _cw_restart_reinit_before_fp=$(jq -er '.serving.first' \
    "$_cw_restart_reinit_before") || return 1
  _cw_restart_reinit_before_recorded=$(jq -er '.issued.recorded_at' \
    "$_cw_restart_reinit_before") || return 1

  _cw_restart_reinit_down_log=$_cw_restart_reinit_dir/down.log
  _cw_restart_reinit_down_rc=0
  cw_run_logged overwrite "scenarios/$_cw_restart_reinit_name/down.log" \
    "$_cw_restart_reinit_down_log" cw_compose down -v --remove-orphans ||
    _cw_restart_reinit_down_rc=$?
  cat "$_cw_restart_reinit_down_log"
  [ "$_cw_restart_reinit_down_rc" -eq 0 ] || return 1

  if ! _cw_restart_reinit_containers=$(cw_project_containers); then
    cw_fail "could not inspect containers after reinit down"
    return 1
  fi
  if ! _cw_restart_reinit_volumes=$(cw_project_volumes); then
    cw_fail "could not inspect volumes after reinit down"
    return 1
  fi
  _cw_restart_reinit_removed=false
  if [ -z "$_cw_restart_reinit_containers" ] &&
    [ -z "$_cw_restart_reinit_volumes" ]; then
    _cw_restart_reinit_removed=true
  fi
  if [ "${CW_E2E_OWNED:-0}" != 1 ] || [ "${CW_E2E_STARTED:-0}" != 1 ] ||
    ! cw_run_metadata_owned; then
    cw_fail "run is no longer active or owned; refusing to recreate volumes"
    return 1
  fi

  _cw_restart_reinit_up_log=$_cw_restart_reinit_dir/up.log
  _cw_restart_reinit_up_rc=0
  cw_run_logged overwrite "scenarios/$_cw_restart_reinit_name/up.log" \
    "$_cw_restart_reinit_up_log" cw_up_start ||
    _cw_restart_reinit_up_rc=$?
  cat "$_cw_restart_reinit_up_log"
  [ "$_cw_restart_reinit_up_rc" -eq 0 ] || return 1

  _cw_restart_reinit_ssl_absent=true
  for _cw_restart_reinit_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_restart_reinit_code=$(cw_cluster_admin_status_for \
      "$_cw_restart_reinit_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls/1)
    if [ "$_cw_restart_reinit_code" != 404 ]; then
      _cw_restart_reinit_ssl_absent=false
    fi
  done
  _cw_restart_reinit_issued_absent=false
  if _cw_restart_reinit_issued_value=$(cw_etcdctl get --prefix \
    /certwarden/issued --keys-only 2> /dev/null); then
    _cw_restart_reinit_issued_value=$(printf '%s\n' \
      "$_cw_restart_reinit_issued_value" | sed '/^$/d')
    if [ -z "$_cw_restart_reinit_issued_value" ]; then
      _cw_restart_reinit_issued_absent=true
    fi
  fi

  _cw_restart_reinit_wait=0
  while [ "$(date +%s)" -le "$_cw_restart_reinit_before_recorded" ]; do
    _cw_restart_reinit_wait=$((_cw_restart_reinit_wait + 1))
    if [ "$_cw_restart_reinit_wait" -gt 10 ]; then
      cw_fail "clock did not advance past the old issuance"
      return 1
    fi
    sleep 1
  done

  _cw_restart_reinit_cycle=reinit-first-a
  _cw_restart_reinit_cycle_rc=0
  cw_cluster_cycle a "$_cw_restart_reinit_cycle" ||
    _cw_restart_reinit_cycle_rc=$?
  _cw_restart_reinit_cert=false
  if [ "$_cw_restart_reinit_cycle_rc" -eq 0 ] &&
    cw_assert_no_cloudflare \
      "$CW_E2E_RUN_DIR/cycles/$_cw_restart_reinit_cycle.log" &&
    cw_scenario_assert_write_required \
      "$CW_E2E_RUN_DIR/cycles/$_cw_restart_reinit_cycle.log" &&
    cw_scenario_wait_converged \
      "$_cw_restart_reinit_name" after-first-issuance \
      alpha.certwarden.test \
      "$CW_E2E_APISIX1_SSL_PORT" \
      "$CW_E2E_APISIX2_SSL_PORT" \
      "$CW_E2E_APISIX3_SSL_PORT" &&
    cw_cluster_assert_converged \
      "$_cw_restart_reinit_name-first" \
      alpha.certwarden.test \
      alpha.certwarden.test beta.certwarden.test; then
    _cw_restart_reinit_cert=true
  fi

  _cw_restart_reinit_issued_valid=false
  if cw_assert_issued_copy 1; then
    _cw_restart_reinit_issued_valid=true
  fi
  cw_record_issued 1 || true
  _cw_restart_reinit_lock=false
  if cw_assert_lock_clear; then
    _cw_restart_reinit_lock=true
  fi
  cw_record_lock
  cw_scenario_restart_snapshot \
    "$_cw_restart_reinit_name" after || return 1
  _cw_restart_reinit_after=$_cw_restart_reinit_dir/after/snapshot.json
  _cw_restart_reinit_after_fp=$(jq -er '.serving.first' \
    "$_cw_restart_reinit_after") || return 1
  _cw_restart_reinit_after_recorded=$(jq -er '.issued.recorded_at' \
    "$_cw_restart_reinit_after") || return 1

  _cw_restart_reinit_fresh=false
  if cw_scenario_restart_assert_reinitialized \
    "$_cw_restart_reinit_before" "$_cw_restart_reinit_after"; then
    _cw_restart_reinit_fresh=true
  fi
  _cw_restart_reinit_new_certificate=false
  if [ -n "$_cw_restart_reinit_after_fp" ] &&
    [ "$_cw_restart_reinit_after_fp" != \
      "$_cw_restart_reinit_before_fp" ]; then
    _cw_restart_reinit_new_certificate=true
  fi
  _cw_restart_reinit_namespace=false
  if cw_cluster_assert_issued_namespace &&
    cw_cluster_assert_single_ssl; then
    _cw_restart_reinit_namespace=true
  fi
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true

  jq -n \
    --argjson down_rc "$_cw_restart_reinit_down_rc" \
    --argjson up_rc "$_cw_restart_reinit_up_rc" \
    --argjson resources_removed "$_cw_restart_reinit_removed" \
    --argjson ssl_absent_before_cycle \
    "$_cw_restart_reinit_ssl_absent" \
    --argjson issued_absent_before_cycle \
    "$_cw_restart_reinit_issued_absent" \
    --argjson cycle_rc "$_cw_restart_reinit_cycle_rc" \
    --argjson new_certificate \
    "$_cw_restart_reinit_new_certificate" \
    --argjson issued_copy_valid \
    "$_cw_restart_reinit_issued_valid" \
    --argjson lock_clear "$_cw_restart_reinit_lock" \
    --argjson fresh_issuance "$_cw_restart_reinit_fresh" \
    --argjson namespace_converged \
    "$_cw_restart_reinit_namespace" \
    --arg before "$_cw_restart_reinit_before_fp" \
    --arg after "$_cw_restart_reinit_after_fp" \
    --argjson recorded_before \
    "$_cw_restart_reinit_before_recorded" \
    --argjson recorded_after \
    "$_cw_restart_reinit_after_recorded" \
    '{down_rc: $down_rc, up_rc: $up_rc,
      resources_removed: $resources_removed,
      ssl_absent_before_cycle: $ssl_absent_before_cycle,
      issued_absent_before_cycle: $issued_absent_before_cycle,
      cycle_rc: $cycle_rc, new_certificate: $new_certificate,
      issued_copy_valid: $issued_copy_valid, lock_clear: $lock_clear,
      fresh_issuance: $fresh_issuance,
      namespace_converged: $namespace_converged,
      before_sha256: $before, after_sha256: $after,
      issued_recorded_at_before: $recorded_before,
      issued_recorded_at_after: $recorded_after}' \
    > "$_cw_restart_reinit_dir/details.json"

  [ "$_cw_restart_reinit_down_rc" -eq 0 ] &&
    [ "$_cw_restart_reinit_up_rc" -eq 0 ] &&
    [ "$_cw_restart_reinit_removed" = true ] &&
    [ "$_cw_restart_reinit_ssl_absent" = true ] &&
    [ "$_cw_restart_reinit_issued_absent" = true ] &&
    [ "$_cw_restart_reinit_cycle_rc" -eq 0 ] &&
    [ "$_cw_restart_reinit_cert" = true ] &&
    [ "$_cw_restart_reinit_issued_valid" = true ] &&
    [ "$_cw_restart_reinit_lock" = true ] &&
    [ "$_cw_restart_reinit_fresh" = true ] &&
    [ "$_cw_restart_reinit_new_certificate" = true ] &&
    [ "$_cw_restart_reinit_namespace" = true ]
}

cw_scenario_restart_simultaneous_body() {
  _cw_restart_sim_name=$1
  _cw_restart_sim_dir=$(cw_scenario_path "$_cw_restart_sim_name")
  cw_scenario_ensure_base "$_cw_restart_sim_name" || return 1
  cw_scenario_event "$_cw_restart_sim_name" restart \
    'stop all long-running services, then start them together'
  cw_scenario_restart_snapshot \
    "$_cw_restart_sim_name" before || return 1
  _cw_restart_sim_before=$_cw_restart_sim_dir/before/snapshot.json
  _cw_restart_sim_fp=$(jq -er '.serving.first' \
    "$_cw_restart_sim_before") || return 1

  _cw_restart_sim_log=$_cw_restart_sim_dir/simultaneous.log
  _cw_restart_sim_rc=0
  cw_run_logged overwrite "scenarios/$_cw_restart_sim_name/simultaneous.log" \
    "$_cw_restart_sim_log" cw_compose stop \
    etcd1 etcd2 etcd3 apisix1 apisix2 apisix3 pebble challtestsrv ||
    _cw_restart_sim_rc=$?
  cat "$_cw_restart_sim_log"
  if [ "$_cw_restart_sim_rc" -eq 0 ]; then
    cw_run_logged append "scenarios/$_cw_restart_sim_name/simultaneous.log" \
      "$_cw_restart_sim_log" cw_compose up -d \
      etcd1 etcd2 etcd3 apisix1 apisix2 apisix3 pebble challtestsrv ||
      _cw_restart_sim_rc=$?
    cat "$_cw_restart_sim_log"
  fi
  [ "$_cw_restart_sim_rc" -eq 0 ] || return 1

  # APISIX may start before etcd is ready in a simultaneous restart. Record
  # that observation, then reconcile the serving tier after quorum forms.
  _cw_restart_sim_early_apisix=false
  if cw_cluster_check_apisix_one "$CW_E2E_APISIX1_ADMIN_PORT" &&
    cw_cluster_check_apisix_one "$CW_E2E_APISIX2_ADMIN_PORT" &&
    cw_cluster_check_apisix_one "$CW_E2E_APISIX3_ADMIN_PORT"; then
    _cw_restart_sim_early_apisix=true
  fi
  _cw_restart_sim_etcd_ready=false
  if cw_wait_for 'etcd quorum after simultaneous restart' \
    cw_cluster_check_quorum; then
    _cw_restart_sim_etcd_ready=true
  fi
  _cw_restart_sim_deps=false
  if cw_wait_for Pebble cw_check_pebble &&
    cw_wait_for challtestsrv cw_check_challtestsrv; then
    _cw_restart_sim_deps=true
  fi
  _cw_restart_sim_apisix=false
  if [ "$_cw_restart_sim_etcd_ready" = true ] &&
    cw_run_logged append "scenarios/$_cw_restart_sim_name/simultaneous.log" \
      "$_cw_restart_sim_log" cw_compose up -d apisix1 apisix2 apisix3 &&
    cw_wait_for 'APISIX 1' cw_cluster_check_apisix_one \
      "$CW_E2E_APISIX1_ADMIN_PORT" &&
    cw_wait_for 'APISIX 2' cw_cluster_check_apisix_one \
      "$CW_E2E_APISIX2_ADMIN_PORT" &&
    cw_wait_for 'APISIX 3' cw_cluster_check_apisix_one \
      "$CW_E2E_APISIX3_ADMIN_PORT"; then
    _cw_restart_sim_apisix=true
  fi
  cw_scenario_wait_converged \
    "$_cw_restart_sim_name" after-restart \
    alpha.certwarden.test \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" || return 1
  cw_cluster_assert_converged \
    "$_cw_restart_sim_name-restart" \
    alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1

  _cw_restart_sim_keep_rc=0
  for _cw_restart_sim_node in a b c; do
    cw_scenario_restart_keep \
      "$_cw_restart_sim_name" "$_cw_restart_sim_node" \
      "$_cw_restart_sim_fp" || {
        _cw_restart_sim_keep_rc=$?
        break
      }
  done
  cw_scenario_restart_snapshot \
    "$_cw_restart_sim_name" after || return 1
  _cw_restart_sim_after=$_cw_restart_sim_dir/after/snapshot.json
  _cw_restart_sim_preserved=false
  if cw_scenario_restart_assert_preserved \
    "$_cw_restart_sim_before" "$_cw_restart_sim_after"; then
    _cw_restart_sim_preserved=true
  fi
  _cw_restart_sim_ids=false
  if cw_scenario_restart_assert_containers_unchanged \
    "$_cw_restart_sim_before" "$_cw_restart_sim_after"; then
    _cw_restart_sim_ids=true
  fi
  _cw_restart_sim_volumes=false
  if cw_scenario_restart_assert_volumes_preserved \
    "$_cw_restart_sim_before" "$_cw_restart_sim_after"; then
    _cw_restart_sim_volumes=true
  fi
  _cw_restart_sim_quorum=false
  if cw_cluster_check_quorum; then
    _cw_restart_sim_quorum=true
  fi
  _cw_restart_sim_lock=false
  if cw_assert_lock_clear; then
    _cw_restart_sim_lock=true
  fi
  cw_record_lock
  cw_scenario_record_dependencies \
    "$_cw_restart_sim_name" after-restart || true
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true

  jq -n \
    --argjson restart_rc "$_cw_restart_sim_rc" \
    --argjson apisix_ready_before_etcd \
    "$_cw_restart_sim_early_apisix" \
    --argjson etcd_ready "$_cw_restart_sim_etcd_ready" \
    --argjson dependencies_ready "$_cw_restart_sim_deps" \
    --argjson apisix_ready "$_cw_restart_sim_apisix" \
    --argjson container_ids_unchanged "$_cw_restart_sim_ids" \
    --argjson volumes_preserved "$_cw_restart_sim_volumes" \
    --argjson state_preserved "$_cw_restart_sim_preserved" \
    --argjson keep_cycle_rc "$_cw_restart_sim_keep_rc" \
    --argjson quorum_restored "$_cw_restart_sim_quorum" \
    --argjson lock_clear "$_cw_restart_sim_lock" \
    --arg before "$_cw_restart_sim_fp" \
    '{restart_rc: $restart_rc,
      apisix_ready_before_etcd: $apisix_ready_before_etcd,
      etcd_ready: $etcd_ready,
      dependencies_ready: $dependencies_ready,
      apisix_ready: $apisix_ready,
      container_ids_unchanged: $container_ids_unchanged,
      volumes_preserved: $volumes_preserved,
      state_preserved: $state_preserved,
      keep_cycle_rc: $keep_cycle_rc,
      quorum_restored: $quorum_restored,
      lock_clear: $lock_clear,
      serving_sha256: $before}' \
    > "$_cw_restart_sim_dir/details.json"

  [ "$_cw_restart_sim_rc" -eq 0 ] &&
    [ "$_cw_restart_sim_etcd_ready" = true ] &&
    [ "$_cw_restart_sim_deps" = true ] &&
    [ "$_cw_restart_sim_apisix" = true ] &&
    [ "$_cw_restart_sim_ids" = true ] &&
    [ "$_cw_restart_sim_volumes" = true ] &&
    [ "$_cw_restart_sim_preserved" = true ] &&
    [ "$_cw_restart_sim_keep_rc" -eq 0 ] &&
    [ "$_cw_restart_sim_quorum" = true ] &&
    [ "$_cw_restart_sim_lock" = true ]
}

cw_scenario_restart_ordered_body() {
  _cw_restart_ordered_name=$1
  _cw_restart_ordered_dir=$(cw_scenario_path \
    "$_cw_restart_ordered_name")
  cw_scenario_ensure_base "$_cw_restart_ordered_name" || return 1
  cw_scenario_event "$_cw_restart_ordered_name" restart \
    'stop all; start etcd and wait for quorum; start APISIX; run Certwardens'
  cw_scenario_restart_snapshot \
    "$_cw_restart_ordered_name" before || return 1
  _cw_restart_ordered_before=$_cw_restart_ordered_dir/before/snapshot.json
  _cw_restart_ordered_fp=$(jq -er '.serving.first' \
    "$_cw_restart_ordered_before") || return 1

  _cw_restart_ordered_log=$_cw_restart_ordered_dir/ordered.log
  _cw_restart_ordered_rc=0
  cw_run_logged overwrite "scenarios/$_cw_restart_ordered_name/ordered.log" \
    "$_cw_restart_ordered_log" cw_compose stop \
    etcd1 etcd2 etcd3 apisix1 apisix2 apisix3 pebble challtestsrv ||
    _cw_restart_ordered_rc=$?
  cat "$_cw_restart_ordered_log"
  if [ "$_cw_restart_ordered_rc" -eq 0 ]; then
    cw_run_logged append "scenarios/$_cw_restart_ordered_name/ordered.log" \
      "$_cw_restart_ordered_log" cw_compose up -d etcd1 etcd2 etcd3 ||
      _cw_restart_ordered_rc=$?
    cat "$_cw_restart_ordered_log"
  fi
  [ "$_cw_restart_ordered_rc" -eq 0 ] || return 1

  _cw_restart_ordered_etcd=false
  if cw_wait_for 'etcd quorum before APISIX' \
    cw_cluster_check_quorum; then
    _cw_restart_ordered_etcd=true
    cw_scenario_event "$_cw_restart_ordered_name" etcd-ready \
      'quorum 3 reached before APISIX start'
  fi
  if [ "$_cw_restart_ordered_etcd" = true ]; then
    cw_run_logged append "scenarios/$_cw_restart_ordered_name/ordered.log" \
      "$_cw_restart_ordered_log" cw_compose up -d apisix1 apisix2 apisix3 ||
      _cw_restart_ordered_rc=$?
    cat "$_cw_restart_ordered_log"
  fi
  [ "$_cw_restart_ordered_rc" -eq 0 ] || return 1

  _cw_restart_ordered_apisix=false
  if cw_wait_for 'APISIX 1' cw_cluster_check_apisix_one \
    "$CW_E2E_APISIX1_ADMIN_PORT" &&
    cw_wait_for 'APISIX 2' cw_cluster_check_apisix_one \
      "$CW_E2E_APISIX2_ADMIN_PORT" &&
    cw_wait_for 'APISIX 3' cw_cluster_check_apisix_one \
      "$CW_E2E_APISIX3_ADMIN_PORT"; then
    _cw_restart_ordered_apisix=true
    cw_scenario_event "$_cw_restart_ordered_name" apisix-ready \
      'all Admin endpoints ready before Certwarden Cycles'
  fi
  _cw_restart_ordered_deps=false
  if cw_run_logged append "scenarios/$_cw_restart_ordered_name/ordered.log" \
    "$_cw_restart_ordered_log" cw_compose up -d pebble challtestsrv &&
    cw_wait_for Pebble cw_check_pebble &&
    cw_wait_for challtestsrv cw_check_challtestsrv; then
    _cw_restart_ordered_deps=true
  fi
  cat "$_cw_restart_ordered_log"
  cw_scenario_wait_converged \
    "$_cw_restart_ordered_name" after-restart \
    alpha.certwarden.test \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" || return 1
  cw_cluster_assert_converged \
    "$_cw_restart_ordered_name-restart" \
    alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1

  _cw_restart_ordered_keep_rc=0
  for _cw_restart_ordered_node in a b c; do
    cw_scenario_restart_keep \
      "$_cw_restart_ordered_name" "$_cw_restart_ordered_node" \
      "$_cw_restart_ordered_fp" || {
        _cw_restart_ordered_keep_rc=$?
        break
      }
  done
  cw_scenario_restart_snapshot \
    "$_cw_restart_ordered_name" after || return 1
  _cw_restart_ordered_after=$_cw_restart_ordered_dir/after/snapshot.json
  _cw_restart_ordered_preserved=false
  if cw_scenario_restart_assert_preserved \
    "$_cw_restart_ordered_before" "$_cw_restart_ordered_after"; then
    _cw_restart_ordered_preserved=true
  fi
  _cw_restart_ordered_ids=false
  if cw_scenario_restart_assert_containers_unchanged \
    "$_cw_restart_ordered_before" "$_cw_restart_ordered_after"; then
    _cw_restart_ordered_ids=true
  fi
  _cw_restart_ordered_volumes=false
  if cw_scenario_restart_assert_volumes_preserved \
    "$_cw_restart_ordered_before" "$_cw_restart_ordered_after"; then
    _cw_restart_ordered_volumes=true
  fi
  _cw_restart_ordered_quorum=false
  if cw_cluster_check_quorum; then
    _cw_restart_ordered_quorum=true
  fi
  _cw_restart_ordered_lock=false
  if cw_assert_lock_clear; then
    _cw_restart_ordered_lock=true
  fi
  cw_record_lock
  cw_scenario_record_dependencies \
    "$_cw_restart_ordered_name" after-restart || true
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true

  jq -n \
    --argjson restart_rc "$_cw_restart_ordered_rc" \
    --argjson etcd_ready_first "$_cw_restart_ordered_etcd" \
    --argjson apisix_ready_second "$_cw_restart_ordered_apisix" \
    --argjson dependencies_ready "$_cw_restart_ordered_deps" \
    --argjson certwardens_converged \
    "$([ "$_cw_restart_ordered_keep_rc" -eq 0 ] && printf true || printf false)" \
    --argjson container_ids_unchanged "$_cw_restart_ordered_ids" \
    --argjson volumes_preserved "$_cw_restart_ordered_volumes" \
    --argjson state_preserved "$_cw_restart_ordered_preserved" \
    --argjson keep_cycle_rc "$_cw_restart_ordered_keep_rc" \
    --argjson quorum_restored "$_cw_restart_ordered_quorum" \
    --argjson lock_clear "$_cw_restart_ordered_lock" \
    --arg before "$_cw_restart_ordered_fp" \
    '{restart_rc: $restart_rc,
      etcd_ready_first: $etcd_ready_first,
      apisix_ready_second: $apisix_ready_second,
      dependencies_ready: $dependencies_ready,
      certwardens_converged: $certwardens_converged,
      container_ids_unchanged: $container_ids_unchanged,
      volumes_preserved: $volumes_preserved,
      state_preserved: $state_preserved,
      keep_cycle_rc: $keep_cycle_rc,
      quorum_restored: $quorum_restored,
      lock_clear: $lock_clear,
      serving_sha256: $before}' \
    > "$_cw_restart_ordered_dir/details.json"

  [ "$_cw_restart_ordered_rc" -eq 0 ] &&
    [ "$_cw_restart_ordered_etcd" = true ] &&
    [ "$_cw_restart_ordered_apisix" = true ] &&
    [ "$_cw_restart_ordered_deps" = true ] &&
    [ "$_cw_restart_ordered_ids" = true ] &&
    [ "$_cw_restart_ordered_volumes" = true ] &&
    [ "$_cw_restart_ordered_preserved" = true ] &&
    [ "$_cw_restart_ordered_keep_rc" -eq 0 ] &&
    [ "$_cw_restart_ordered_quorum" = true ] &&
    [ "$_cw_restart_ordered_lock" = true ]
}
