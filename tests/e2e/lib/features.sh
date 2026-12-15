#!/bin/sh
# features.sh: extracted from harness.sh.
# Sourced by harness.sh; definitions only.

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
    -e CERTWARDEN_APISIX_ADMIN_URL=http://apisix:9180/apisix/admin/ssls/2 \
    -e CERTWARDEN_APISIX_ADMIN_KEY=e2e-viewer-key \
    -e CERTWARDEN_DOMAINS=recovery.certwarden.test || _cw_recovery_issue_rc=$?
  [ "$_cw_recovery_issue_rc" -ne 0 ] || {
    cw_fail "viewer Admin key unexpectedly deployed the SSL resource"
    return 1
  }
  cw_assert_issued_copy 2 || return 1
  cw_record_issued 2 || return 1
  cw_assert_lock_clear || return 1

  cw_compose stop pebble challtestsrv || return 1
  cw_run_cycle recovery-deploy \
    -e CERTWARDEN_APISIX_ADMIN_URL=http://apisix:9180/apisix/admin/ssls/2 \
    -e CERTWARDEN_APISIX_ADMIN_KEY=e2e-admin-key \
    -e CERTWARDEN_DOMAINS=recovery.certwarden.test || return 1
  cw_wait_cert recovery.certwarden.test "$CW_E2E_TMP/recovery.pem" || return 1
  cw_assert_domains "$CW_E2E_TMP/recovery.pem" \
    recovery.certwarden.test || return 1
  cw_record_cert recovery "$CW_E2E_TMP/recovery.pem" || return 1
  cw_assert_lock_clear || return 1
  cw_record_lock
}

# Read-only baseline check. These features must never start a write-capable
# issuance Cycle when the serving certificate or issued copy cannot be read.
cw_ensure_serving() {
  _cw_ensure_cert=$CW_E2E_TMP/ensure-serving.pem
  mkdir -p "$CW_E2E_TMP"
  if ! cw_fetch_cert alpha.certwarden.test "$_cw_ensure_cert" ||
    [ ! -s "$_cw_ensure_cert" ] ||
    ! cw_cert_covers_host "$_cw_ensure_cert" alpha.certwarden.test; then
    cw_fail "no existing serving Certificate for alpha; run drive issuance first"
    return 1
  fi
  cw_assert_issued_copy 1 || {
    cw_fail "issued copy baseline is unavailable; run drive issuance first"
    return 1
  }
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
  _cw_process_before_fp=$(cw_snapshot_field "$_cw_process_before" \
    .serving_sha256)
  _cw_process_before_volumes=$(cw_project_volumes) || return 1
  _cw_process_log=$CW_E2E_RUN_DIR/persistence/process-restart.log
  _cw_process_rc=0
  cw_run_logged overwrite persistence/process-restart.log \
    "$_cw_process_log" cw_compose restart etcd || _cw_process_rc=$?
  cat "$_cw_process_log"
  if [ "$_cw_process_rc" -eq 0 ]; then
    cw_wait_for etcd cw_check_etcd || _cw_process_rc=$?
  fi
  if [ "$_cw_process_rc" -eq 0 ]; then
    cw_run_logged append persistence/process-restart.log \
      "$_cw_process_log" cw_compose restart apisix ||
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
  _cw_process_after_volumes=$(cw_project_volumes) || return 1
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
  _cw_process_renew_rc=0
  _cw_process_renew_fp=
  _cw_process_renew_fp=$(cw_renew_after_restart \
    renew-after-process-restart "$_cw_process_before_fp") ||
    _cw_process_renew_rc=$?
  _cw_process_result=failure
  if [ "$_cw_process_ids_same" = true ] &&
    [ "$_cw_process_volumes_same" = true ] &&
    [ "$_cw_process_preserved" = true ] &&
    [ "$_cw_process_keep_rc" -eq 0 ] &&
    [ "$_cw_process_renew_rc" -eq 0 ] &&
    [ -n "$_cw_process_renew_fp" ]; then
    _cw_process_result=success
  fi
  jq -n \
    --arg result "$_cw_process_result" \
    --argjson restart_rc "$_cw_process_rc" \
    --argjson container_ids_unchanged "$_cw_process_ids_same" \
    --argjson volumes_preserved "$_cw_process_volumes_same" \
    --argjson state_preserved "$_cw_process_preserved" \
    --argjson keep_cycle_rc "$_cw_process_keep_rc" \
    --argjson renewal_rc "$_cw_process_renew_rc" \
    --arg renewed_fingerprint "$_cw_process_renew_fp" \
    '{
      name: "restart-process",
      result: $result,
      restart_rc: $restart_rc,
      container_ids_unchanged: $container_ids_unchanged,
      volumes_preserved: $volumes_preserved,
      state_preserved: $state_preserved,
      keep_cycle_rc: $keep_cycle_rc,
      renewal_rc: $renewal_rc,
      renewed_fingerprint: $renewed_fingerprint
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
  _cw_recreate_before_fp=$(cw_snapshot_field \
    "$_cw_recreate_before" .serving_sha256)
  _cw_recreate_before_volumes=$(cw_project_volumes) || return 1
  _cw_recreate_log=$CW_E2E_RUN_DIR/persistence/recreate-preserve.log
  _cw_recreate_rc=0
  cw_run_logged overwrite persistence/recreate-preserve.log \
    "$_cw_recreate_log" cw_compose up -d --force-recreate etcd ||
    _cw_recreate_rc=$?
  cat "$_cw_recreate_log"
  if [ "$_cw_recreate_rc" -eq 0 ]; then
    cw_wait_for etcd cw_check_etcd || _cw_recreate_rc=$?
  fi
  if [ "$_cw_recreate_rc" -eq 0 ]; then
    cw_run_logged append persistence/recreate-preserve.log \
      "$_cw_recreate_log" cw_compose up -d --force-recreate apisix ||
      _cw_recreate_rc=$?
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
  _cw_recreate_after_volumes=$(cw_project_volumes) || return 1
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
  _cw_recreate_renew_rc=0
  _cw_recreate_renew_fp=
  _cw_recreate_renew_fp=$(cw_renew_after_restart \
    renew-after-recreate-preserve "$_cw_recreate_before_fp") ||
    _cw_recreate_renew_rc=$?
  _cw_recreate_result=failure
  if [ "$_cw_recreate_ids_changed" = true ] &&
    [ "$_cw_recreate_volumes_same" = true ] &&
    [ "$_cw_recreate_preserved" = true ] &&
    [ "$_cw_recreate_keep_rc" -eq 0 ] &&
    [ "$_cw_recreate_renew_rc" -eq 0 ] &&
    [ -n "$_cw_recreate_renew_fp" ]; then
    _cw_recreate_result=success
  fi
  jq -n \
    --arg result "$_cw_recreate_result" \
    --argjson recreate_rc "$_cw_recreate_rc" \
    --argjson container_ids_changed "$_cw_recreate_ids_changed" \
    --argjson volumes_preserved "$_cw_recreate_volumes_same" \
    --argjson state_preserved "$_cw_recreate_preserved" \
    --argjson keep_cycle_rc "$_cw_recreate_keep_rc" \
    --argjson renewal_rc "$_cw_recreate_renew_rc" \
    --arg renewed_fingerprint "$_cw_recreate_renew_fp" \
    '{
      name: "recreate-preserve",
      result: $result,
      recreate_rc: $recreate_rc,
      container_ids_changed: $container_ids_changed,
      volumes_preserved: $volumes_preserved,
      state_preserved: $state_preserved,
      keep_cycle_rc: $keep_cycle_rc,
      renewal_rc: $renewal_rc,
      renewed_fingerprint: $renewed_fingerprint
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
  cw_run_logged overwrite persistence/reinit-down.log \
    "$_cw_reinit_down_log" cw_compose down -v --remove-orphans ||
    _cw_reinit_down_rc=$?
  cat "$_cw_reinit_down_log"
  if [ "$_cw_reinit_down_rc" -ne 0 ]; then
    return "$_cw_reinit_down_rc"
  fi
  if ! _cw_reinit_containers=$(cw_project_containers); then
    cw_fail "could not inspect containers after reinit down"
    return 1
  fi
  if ! _cw_reinit_volumes=$(cw_project_volumes); then
    cw_fail "could not inspect volumes after reinit down"
    return 1
  fi
  _cw_reinit_removed=false
  if [ -z "$_cw_reinit_containers" ] && [ -z "$_cw_reinit_volumes" ]; then
    _cw_reinit_removed=true
  fi
  if [ "${CW_E2E_OWNED:-0}" != 1 ] || [ "${CW_E2E_STARTED:-0}" != 1 ]; then
    cw_fail "run is no longer active; refusing to recreate volumes"
    return 1
  fi
  if [ -f "$CW_E2E_RUN_DIR/state/env" ]; then
    _cw_reinit_state_gen=$(cw_state_env_value \
      "$CW_E2E_RUN_DIR/state/env" CW_E2E_RUN_GENERATION)
    if [ -n "$_cw_reinit_state_gen" ] &&
      [ "$_cw_reinit_state_gen" != "${CW_E2E_RUN_GENERATION:-}" ]; then
      cw_fail "run generation changed; refusing to recreate volumes"
      return 1
    fi
  fi
  _cw_reinit_up_log=$CW_E2E_RUN_DIR/persistence/reinit-up.log
  _cw_reinit_up_rc=0
  cw_run_logged overwrite persistence/reinit-up.log \
    "$_cw_reinit_up_log" cw_up_start || _cw_reinit_up_rc=$?
  cat "$_cw_reinit_up_log"
  if [ "$_cw_reinit_up_rc" -ne 0 ]; then
    return "$_cw_reinit_up_rc"
  fi
  _cw_reinit_ssl_absent=false
  _cw_reinit_ssl_code=$(cw_admin_status "$CW_E2E_ADMIN_KEY" \
    /apisix/admin/ssls/1)
  if [ "$_cw_reinit_ssl_code" = 404 ]; then
    _cw_reinit_ssl_absent=true
  fi
  _cw_reinit_issued_absent=false
  if _cw_reinit_issued_value=$(cw_etcdctl get \
    /certwarden/issued/1 --print-value-only 2> /dev/null); then
    if [ -z "$_cw_reinit_issued_value" ]; then
      _cw_reinit_issued_absent=true
    fi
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
  _cw_drive_depth=${CW_E2E_DRIVE_DEPTH:-0}
  case $_cw_drive_depth in
    '' | *[!0-9]*) _cw_drive_depth=0 ;;
  esac
  CW_E2E_DRIVE_DEPTH=$((_cw_drive_depth + 1))
  export CW_E2E_DRIVE_DEPTH
  _cw_drive_started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_drive_epoch=$(date +%s)
  _cw_drive_timeout=${CW_E2E_FEATURE_TIMEOUT_SECONDS:-900}
  _cw_drive_call_name=
  _cw_drive_call_fn=
  _cw_drive_call_started=
  _cw_drive_call_epoch=
  _cw_drive_call_timeout=
  eval "_cw_drive_${_cw_drive_depth}_name=\$1"
  eval "_cw_drive_${_cw_drive_depth}_fn=\$2"
  eval "_cw_drive_${_cw_drive_depth}_started=\$_cw_drive_started"
  eval "_cw_drive_${_cw_drive_depth}_epoch=\$_cw_drive_epoch"
  eval "_cw_drive_${_cw_drive_depth}_timeout=\$_cw_drive_timeout"
  eval "_cw_drive_call_name=\$_cw_drive_${_cw_drive_depth}_name"
  eval "_cw_drive_call_fn=\$_cw_drive_${_cw_drive_depth}_fn"
  rm -f "$CW_E2E_RUN_DIR/features/$_cw_drive_call_name.json" \
    "$CW_E2E_RUN_DIR/scenarios/$_cw_drive_call_name/result.json"
  _cw_drive_rc=0
  "$_cw_drive_call_fn" || _cw_drive_rc=$?
  _cw_drive_depth=$((CW_E2E_DRIVE_DEPTH - 1))
  eval "_cw_drive_call_name=\$_cw_drive_${_cw_drive_depth}_name"
  eval "_cw_drive_call_started=\$_cw_drive_${_cw_drive_depth}_started"
  eval "_cw_drive_call_epoch=\$_cw_drive_${_cw_drive_depth}_epoch"
  eval "_cw_drive_call_timeout=\$_cw_drive_${_cw_drive_depth}_timeout"
  cw_record_feature "$_cw_drive_call_name" "$_cw_drive_rc" \
    "$_cw_drive_call_started" "$_cw_drive_call_timeout" \
    "$_cw_drive_call_epoch"
  CW_E2E_DRIVE_DEPTH=$_cw_drive_depth
  export CW_E2E_DRIVE_DEPTH
  return "$_cw_drive_rc"
}

cw_renew_after_restart() {
  _cw_renew_after_name=$1
  _cw_renew_after_old=$2
  _cw_renew_after_sni=alpha.certwarden.test
  _cw_renew_after_log=$CW_E2E_RUN_DIR/cycles/$_cw_renew_after_name.log
  cw_run_cycle "$_cw_renew_after_name" -e CERTWARDEN_RENEW_THRESHOLD_DAYS=30 \
    > /dev/null || return 1
  cw_assert_no_cloudflare "$_cw_renew_after_log" > /dev/null || return 1
  cw_assert_acme_dns01_log "$_cw_renew_after_log" > /dev/null || return 1
  _cw_renew_after_i=0
  while :; do
    if cw_fetch_cert "$_cw_renew_after_sni" \
      "$CW_E2E_TMP/$_cw_renew_after_name.pem" > /dev/null 2>&1 &&
      [ -s "$CW_E2E_TMP/$_cw_renew_after_name.pem" ] &&
      _cw_renew_after_new=$(cw_fingerprint \
        "$CW_E2E_TMP/$_cw_renew_after_name.pem") &&
      [ -n "$_cw_renew_after_new" ] &&
      [ "$_cw_renew_after_new" != "$_cw_renew_after_old" ]; then
      break
    fi
    _cw_renew_after_i=$((_cw_renew_after_i + 1))
    if [ "$_cw_renew_after_i" -gt 60 ]; then
      cw_fail "post-restart Cycle did not replace the serving Certificate"
      return 1
    fi
    sleep 1
  done
  cw_assert_domains "$CW_E2E_TMP/$_cw_renew_after_name.pem" \
    alpha.certwarden.test beta.certwarden.test > /dev/null || return 1
  cw_assert_ssl_snis 1 \
    alpha.certwarden.test beta.certwarden.test > /dev/null || return 1
  cw_assert_issued_copy 1 > /dev/null || return 1
  cw_assert_lock_clear > /dev/null || return 1
  cw_record_cert "$_cw_renew_after_name" \
    "$CW_E2E_TMP/$_cw_renew_after_name.pem" > /dev/null || return 1
  cw_record_issued 1 > /dev/null || return 1
  cw_assert_issued_fingerprint \
    "$CW_E2E_RUN_DIR/issued/1.json" "$_cw_renew_after_new" || return 1
  cw_record_lock > /dev/null || return 1
  printf '%s\n' "$_cw_renew_after_new"
}

cw_domain_state_empty() {
  _cw_domain_empty_json=$(cw_admin_request \
    "$CW_E2E_ADMIN_KEY" /apisix/admin/ssls) || return 1
  printf '%s' "$_cw_domain_empty_json" | jq -e '
    (.list | type) == "array" and (.list | length) == 0
  ' > /dev/null || return 1
  _cw_domain_empty_keys=$(cw_etcdctl get --prefix /certwarden/issued \
    --keys-only 2> /dev/null) || return 1
  _cw_domain_empty_keys=$(printf '%s\n' "$_cw_domain_empty_keys" |
    sed '/^$/d')
  [ -z "$_cw_domain_empty_keys" ] || return 1
  cw_assert_lock_clear
}

cw_domain_state_cleanup() {
  _cw_domain_cleanup_has_ssl=false
  _cw_domain_cleanup_json=$(cw_admin_request \
    "$CW_E2E_ADMIN_KEY" /apisix/admin/ssls) || return 1
  _cw_domain_cleanup_ids=$(printf '%s' "$_cw_domain_cleanup_json" | jq -er '
    if ((.list // null) | type) != "array" then error("missing SSL list")
    else (.list[]? | (.value.id // .id // empty) | tostring) end
  ') || {
    cw_fail "could not parse SSL resource list before cleanup"
    return 1
  }
  for _cw_domain_cleanup_id in $_cw_domain_cleanup_ids; do
    case $_cw_domain_cleanup_id in
      1) _cw_domain_cleanup_has_ssl=true ;;
      *)
        cw_fail "refusing to delete unrelated SSL resource $_cw_domain_cleanup_id"
        return 1
        ;;
    esac
  done
  _cw_domain_cleanup_has_issued=false
  _cw_domain_cleanup_keys=$(cw_etcdctl get --prefix \
    /certwarden/issued --keys-only 2> /dev/null) || {
      cw_fail "could not read the issued namespace before cleanup"
      return 1
    }
  for _cw_domain_cleanup_key in $(printf '%s\n' \
    "$_cw_domain_cleanup_keys" | sed '/^$/d'); do
    case $_cw_domain_cleanup_key in
      /certwarden/issued/1) _cw_domain_cleanup_has_issued=true ;;
      *)
        cw_fail "refusing to delete unrelated issued key $_cw_domain_cleanup_key"
        return 1
        ;;
    esac
  done
  if [ "$_cw_domain_cleanup_has_ssl" = true ]; then
    _cw_domain_cleanup_code=$(cw_admin_delete_status \
      "$CW_E2E_ADMIN_KEY" /apisix/admin/ssls/1)
    case $_cw_domain_cleanup_code in
      200 | 204 | 404) ;;
      *)
        cw_fail "failed to delete SSL resource 1 (HTTP $_cw_domain_cleanup_code)"
        return 1
        ;;
    esac
  fi
  if [ "$_cw_domain_cleanup_has_issued" = true ]; then
    cw_etcdctl del /certwarden/issued/1 > /dev/null 2>&1 || {
      cw_fail "failed to delete issued copy 1"
      return 1
    }
  fi
  cw_wait_for "domain state cleanup" cw_domain_state_empty
}

cw_feature_domain_expansion() {
  rm -f "$CW_E2E_RUN_DIR/scenarios/domain-expansion/result.json"
  _cw_domain_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_domain_started_epoch=$(date +%s)
  _cw_domain_timeout=${CW_E2E_FEATURE_TIMEOUT_SECONDS:-300}
  cw_domain_state_cleanup || return 1

  cw_run_cycle domain-initial \
    -e CERTWARDEN_DOMAINS=alpha.certwarden.test \
    -e CERTWARDEN_APISIX_SNIS=alpha.certwarden.test || return 1
  _cw_domain_initial_log=$CW_E2E_RUN_DIR/cycles/domain-initial.log
  cw_assert_no_cloudflare "$_cw_domain_initial_log" || return 1
  cw_assert_acme_dns01_log "$_cw_domain_initial_log" || return 1
  cw_wait_cert_without alpha.certwarden.test beta.certwarden.test \
    "$CW_E2E_TMP/domain-initial.pem" || return 1
  cw_assert_domains "$CW_E2E_TMP/domain-initial.pem" \
    alpha.certwarden.test || return 1
  cw_assert_not_domain "$CW_E2E_TMP/domain-initial.pem" \
    beta.certwarden.test || return 1
  _cw_domain_before_fp=$(cw_fingerprint \
    "$CW_E2E_TMP/domain-initial.pem") || return 1
  cw_assert_ssl_snis 1 alpha.certwarden.test || return 1
  cw_assert_issued_copy 1 || return 1
  cw_assert_lock_clear || return 1

  cw_run_cycle domain-expand \
    -e CERTWARDEN_DOMAINS=alpha.certwarden.test,beta.certwarden.test \
    -e CERTWARDEN_APISIX_SNIS=alpha.certwarden.test,beta.certwarden.test \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=30 || return 1
  _cw_domain_expand_log=$CW_E2E_RUN_DIR/cycles/domain-expand.log
  cw_assert_no_cloudflare "$_cw_domain_expand_log" || return 1
  cw_assert_acme_dns01_log "$_cw_domain_expand_log" || return 1
  _cw_domain_i=0
  while :; do
    if cw_fetch_cert alpha.certwarden.test \
      "$CW_E2E_TMP/domain-expanded.pem" &&
      [ -s "$CW_E2E_TMP/domain-expanded.pem" ] &&
      _cw_domain_after_fp=$(cw_fingerprint \
        "$CW_E2E_TMP/domain-expanded.pem") &&
      [ -n "$_cw_domain_after_fp" ] &&
      [ "$_cw_domain_after_fp" != "$_cw_domain_before_fp" ]; then
      break
    fi
    _cw_domain_i=$((_cw_domain_i + 1))
    if [ "$_cw_domain_i" -gt 60 ]; then
      cw_fail "domain expansion did not replace the serving Certificate"
      return 1
    fi
    sleep 1
  done
  cw_assert_domains "$CW_E2E_TMP/domain-expanded.pem" \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_assert_ssl_snis 1 \
    alpha.certwarden.test beta.certwarden.test || return 1
  _cw_domain_ssl_count=$(cw_admin_request \
    "$CW_E2E_ADMIN_KEY" /apisix/admin/ssls) || return 1
  printf '%s' "$_cw_domain_ssl_count" | jq -e '
    ((.list // []) | length) == 1
    and (((.list[0].value.id // .list[0].id) // "") == "1")
  ' > /dev/null || {
    cw_fail "domain expansion left more than one SSL resource"
    return 1
  }
  cw_assert_issued_copy 1 || return 1
  cw_assert_lock_clear || return 1
  cw_record_cert domain-expanded \
    "$CW_E2E_TMP/domain-expanded.pem" || return 1
  cw_record_issued 1 || return 1
  _cw_domain_issued_fp=$(jq -er '.fullchain_sha256 // empty' \
    "$CW_E2E_RUN_DIR/issued/1.json") || return 1
  cw_assert_issued_fingerprint \
    "$CW_E2E_RUN_DIR/issued/1.json" "$_cw_domain_after_fp" || return 1
  cw_record_lock
  mkdir -p "$CW_E2E_RUN_DIR/scenarios/domain-expansion"
  jq -n \
    --arg before "$_cw_domain_before_fp" \
    --arg after "$_cw_domain_after_fp" \
    --arg issued "$_cw_domain_issued_fp" \
    --arg started_at "$_cw_domain_started_at" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg topology "${CW_E2E_TOPOLOGY:-single-node-bridge}" \
    --argjson simulation "${CW_E2E_SIMULATION:-true}" \
    --argjson duration_seconds \
    "$(($(date +%s) - _cw_domain_started_epoch))" \
    --argjson timeout_seconds "$_cw_domain_timeout" \
    '{schema: 1, scenario: "domain-expansion", name: "domain-expansion",
      issue: 14, tier: "pr", manual: true,
      topology: $topology, simulation: $simulation,
      result: "success", rc: 0,
      before_domains: ["alpha.certwarden.test"],
      after_domains: ["alpha.certwarden.test", "beta.certwarden.test"],
      before_sha256: $before, after_sha256: $after,
      issued_fullchain_sha256: $issued,
      acme: true, dns01: true, started_at: $started_at,
      finished_at: $finished_at, duration_seconds: $duration_seconds,
      timeout_seconds: $timeout_seconds}' \
    > "$CW_E2E_RUN_DIR/scenarios/domain-expansion/result.json"
}

cw_feature_all() {
  cw_drive_one issuance cw_feature_issuance || return 1
  cw_drive_one domain-expansion cw_feature_domain_expansion || return 1
  cw_drive_one renewal cw_feature_renewal || return 1
  cw_drive_one keep cw_feature_keep || return 1
  cw_drive_one restart-process cw_feature_restart_process || return 1
  cw_drive_one recreate-preserve cw_feature_recreate_preserve || return 1
  cw_drive_one reinit-volumes cw_feature_reinit_volumes || return 1
  cw_drive_one recovery cw_feature_recovery || return 1
}
