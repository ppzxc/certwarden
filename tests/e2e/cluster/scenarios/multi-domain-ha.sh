#!/bin/sh
# Multi-Domain set HA: two independent Domain sets / SSL resources / lock keys
# contend concurrently across three Nodes, a pre-seeded SSL resource without an
# issued copy stays keep with no ACME call, and threshold-due renewal rotates
# only the targeted SSL resource across all three APISIX endpoints.
# Sourced by cluster/harness.sh.

cw_multi_domain_admin_url() {
  case $1 in
    a) _cw_md_apisix=apisix1 ;;
    b) _cw_md_apisix=apisix2 ;;
    c) _cw_md_apisix=apisix3 ;;
    *) return 1 ;;
  esac
  printf 'http://%s:9180/apisix/admin/ssls/%s\n' "$_cw_md_apisix" "$2"
}

cw_multi_domain_run() {
  _cw_md_node=$1
  _cw_md_name=$2
  _cw_md_domains=$3
  _cw_md_lock_key=$4
  _cw_md_ssl_id=$5
  _cw_md_threshold=${6:-0}
  _cw_md_admin_url=$(cw_multi_domain_admin_url "$_cw_md_node" "$_cw_md_ssl_id") ||
    return 1
  cw_cluster_cycle "$_cw_md_node" "$_cw_md_name" \
    -e CERTWARDEN_DOMAINS="$_cw_md_domains" \
    -e CERTWARDEN_APISIX_SNIS="$_cw_md_domains" \
    -e CERTWARDEN_ETCD_LOCK_KEY="$_cw_md_lock_key" \
    -e CERTWARDEN_APISIX_ADMIN_URL="$_cw_md_admin_url" \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS="$_cw_md_threshold"
}

cw_multi_domain_run_one() {
  cw_multi_domain_run "$1" "$2" alpha.certwarden.test /locks/certwarden/1 1 0
}

cw_multi_domain_run_two() {
  cw_multi_domain_run "$1" "$2" \
    gamma.certwarden.test,delta.certwarden.test /locks/certwarden/2 2 0
}

cw_multi_domain_converged_fp() {
  cw_scenario_converged_fingerprint "$1" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT"
}

cw_multi_domain_state_empty() {
  _cw_md_empty_issued=$(cw_etcdctl get --prefix \
    /certwarden/issued --keys-only 2> /dev/null | sed '/^$/d') || return 1
  [ -z "$_cw_md_empty_issued" ] || return 1
  for _cw_md_empty_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_md_empty_json=$(cw_cluster_admin_request_for \
      "$_cw_md_empty_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls) || return 1
    printf '%s' "$_cw_md_empty_json" | jq -e '
      (.list | type) == "array" and (.list | length) == 0
    ' > /dev/null || return 1
  done
  cw_assert_lock_clear
}

cw_multi_domain_delete_resource() {
  _cw_md_del_id=$1
  for _cw_md_del_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_md_del_code=$(cw_cluster_admin_delete_for \
      "$_cw_md_del_port" "$CW_E2E_ADMIN_KEY" \
      "/apisix/admin/ssls/$_cw_md_del_id")
    case $_cw_md_del_code in
      200 | 204 | 404) ;;
      *)
        cw_fail "failed to delete SSL resource $_cw_md_del_id on Admin port $_cw_md_del_port (HTTP $_cw_md_del_code)"
        return 1
        ;;
    esac
  done
  cw_etcdctl del "/certwarden/issued/$_cw_md_del_id" > /dev/null 2>&1 || return 1
}

cw_multi_domain_resource_absent() {
  _cw_md_abs_id=$1
  _cw_md_abs_val=$(cw_etcdctl get "/certwarden/issued/$_cw_md_abs_id" \
    --print-value-only 2> /dev/null) || return 1
  [ -z "$_cw_md_abs_val" ] || return 1
  for _cw_md_abs_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_md_abs_json=$(cw_cluster_admin_request_for \
      "$_cw_md_abs_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls) || return 1
    printf '%s' "$_cw_md_abs_json" | jq -e --arg id "$_cw_md_abs_id" '
      (.list | type) == "array"
      and ([.list[]? | ((.value.id // .id // empty) | tostring) == $id] | any | not)
    ' > /dev/null || return 1
  done
}

cw_multi_domain_ssl2_absent() {
  cw_multi_domain_resource_absent 2
}

cw_multi_domain_cleanup() {
  for _cw_md_lock_key in /locks/certwarden /locks/certwarden/1 /locks/certwarden/2; do
    _cw_md_lock_val=$(cw_etcdctl get "$_cw_md_lock_key" \
      --print-value-only 2> /dev/null) || return 1
    [ -z "$_cw_md_lock_val" ] || {
      cw_fail "lock $_cw_md_lock_key is held before multi-domain-ha"
      return 1
    }
  done
  _cw_md_delete_ids=
  for _cw_md_clean_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_md_clean_json=$(cw_cluster_admin_request_for \
      "$_cw_md_clean_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls) || return 1
    _cw_md_clean_ids=$(printf '%s' "$_cw_md_clean_json" | jq -r '
      if ((.list // null) | type) != "array" then error("missing SSL list")
      else (.list[]? | (.value.id // .id // empty) | tostring) end
    ') || return 1
    for _cw_md_clean_id in $_cw_md_clean_ids; do
      case $_cw_md_clean_id in
        1 | 2)
          case " $_cw_md_delete_ids " in
            *" $_cw_md_clean_id "*) ;;
            *) _cw_md_delete_ids="$_cw_md_delete_ids $_cw_md_clean_id" ;;
          esac
          ;;
        *)
          cw_fail "refusing to delete unrelated SSL resource $_cw_md_clean_id"
          return 1
          ;;
      esac
    done
  done
  _cw_md_issued_keys=$(cw_etcdctl get --prefix \
    /certwarden/issued --keys-only 2> /dev/null | sed '/^$/d') || return 1
  for _cw_md_issued_key in $_cw_md_issued_keys; do
    case $_cw_md_issued_key in
      /certwarden/issued/1 | /certwarden/issued/2)
        _cw_md_issued_id=${_cw_md_issued_key##*/}
        case " $_cw_md_delete_ids " in
          *" $_cw_md_issued_id "*) ;;
          *) _cw_md_delete_ids="$_cw_md_delete_ids $_cw_md_issued_id" ;;
        esac
        ;;
      *)
        cw_fail "refusing to delete unrelated issued key $_cw_md_issued_key"
        return 1
        ;;
    esac
  done
  for _cw_md_clean_id in $_cw_md_delete_ids; do
    cw_multi_domain_delete_resource "$_cw_md_clean_id" || return 1
  done
  cw_wait_for "multi-domain state cleanup" cw_multi_domain_state_empty
}

cw_multi_domain_assert_lock_clear() {
  _cw_md_lock_key=$1
  _cw_md_lock_val=$(cw_etcdctl get "$_cw_md_lock_key" \
    --print-value-only 2> /dev/null) || return 1
  [ -z "$_cw_md_lock_val" ] || {
    cw_fail "lock $_cw_md_lock_key was not released ($_cw_md_lock_val)"
    return 1
  }
}

cw_multi_domain_assert_roles() {
  _cw_md_prefix=$1
  _cw_md_acme_count=0
  _cw_md_occupied_count=0
  for _cw_md_node in a b c; do
    _cw_md_log=$CW_E2E_RUN_DIR/cycles/$_cw_md_prefix-$_cw_md_node.log
    _cw_md_rc_file=$CW_E2E_RUN_DIR/cycles/$_cw_md_prefix-$_cw_md_node.rc
    [ -f "$_cw_md_rc_file" ] || return 1
    _cw_md_rc=$(cat "$_cw_md_rc_file")
    [ "${_cw_md_rc:-1}" -eq 0 ] || {
      cw_fail "multi-domain Cycle $_cw_md_prefix-$_cw_md_node exited $_cw_md_rc"
      return 1
    }
    cw_assert_no_cloudflare "$_cw_md_log" || return 1
    if cw_scenario_log_has_acme "$_cw_md_log"; then
      _cw_md_acme_count=$((_cw_md_acme_count + 1))
    elif cw_scenario_log_has_occupied "$_cw_md_log"; then
      _cw_md_occupied_count=$((_cw_md_occupied_count + 1))
    fi
  done
  [ "$_cw_md_acme_count" -eq 1 ] || {
    cw_fail "expected 1 ACME leader for $_cw_md_prefix, got $_cw_md_acme_count"
    return 1
  }
  [ "$_cw_md_occupied_count" -ge 1 ] || {
    cw_fail "expected concurrent 점유 non-leader for $_cw_md_prefix"
    return 1
  }
}

cw_multi_domain_record_all_apisix() {
  _cw_md_rec_id=$1
  for _cw_md_rec_spec in \
    "apisix1:$CW_E2E_APISIX1_ADMIN_PORT" \
    "apisix2:$CW_E2E_APISIX2_ADMIN_PORT" \
    "apisix3:$CW_E2E_APISIX3_ADMIN_PORT"
  do
    cw_cluster_record_apisix \
      "${_cw_md_rec_spec%%:*}" \
      "${_cw_md_rec_spec#*:}" \
      "$_cw_md_rec_id" || true
  done
}

cw_scenario_cluster_multi_domain_ha() {
  _cw_md_dir=$(cw_scenario_path multi-domain-ha)
  mkdir -p "$_cw_md_dir"
  rm -f "$_cw_md_dir/result.json"
  _cw_md_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_md_started_epoch=$(date +%s)
  _cw_md_timeout=${CW_E2E_FEATURE_TIMEOUT_SECONDS:-300}
  cw_multi_domain_cleanup || return 1

  # 1. Truly concurrent contention for two independent Domain sets across 3 Nodes.
  cw_cluster_cycle_concurrent md-set1 cw_multi_domain_run_one a b c &
  _cw_md_pid1=$!
  cw_cluster_cycle_concurrent md-set2 cw_multi_domain_run_two a b c &
  _cw_md_pid2=$!
  _cw_md_wait_rc=0
  wait "$_cw_md_pid1" || _cw_md_wait_rc=1
  wait "$_cw_md_pid2" || _cw_md_wait_rc=1
  [ "$_cw_md_wait_rc" -eq 0 ] || {
    cw_fail "concurrent multi-domain waves failed"
    return 1
  }

  cw_multi_domain_assert_roles md-set1 || return 1
  cw_cluster_assert_converged md-set1 alpha.certwarden.test \
    alpha.certwarden.test || return 1
  cw_cluster_assert_ssl_snis 1 alpha.certwarden.test || return 1
  cw_assert_issued_copy 1 || return 1
  cw_multi_domain_assert_lock_clear /locks/certwarden/1 || return 1

  cw_multi_domain_assert_roles md-set2 || return 1
  cw_cluster_assert_converged md-set2 gamma.certwarden.test \
    gamma.certwarden.test delta.certwarden.test || return 1
  cw_cluster_assert_ssl_snis 2 \
    gamma.certwarden.test delta.certwarden.test || return 1
  cw_assert_issued_copy 2 || return 1
  cw_multi_domain_assert_lock_clear /locks/certwarden/2 || return 1

  _cw_md_fp1_before=$(cw_multi_domain_converged_fp alpha.certwarden.test) ||
    return 1
  _cw_md_fp2_before=$(cw_multi_domain_converged_fp gamma.certwarden.test) ||
    return 1
  [ "$_cw_md_fp1_before" != "$_cw_md_fp2_before" ] || {
    cw_fail "independent Domain sets served identical fingerprints"
    return 1
  }

  # 2. Pre-seeded Certificate takeover: remove /certwarden/issued/2 and verify
  #    a keep Cycle on Node b makes no ACME call and no Admin PUT.
  cw_etcdctl del /certwarden/issued/2 > /dev/null 2>&1 || return 1
  _cw_md_update_before=$(cw_cluster_ssl_update_time \
    "$CW_E2E_APISIX2_ADMIN_PORT" 2) || return 1
  cw_cluster_cycle_keep b md-preseed-keep \
    -e CERTWARDEN_DOMAINS=gamma.certwarden.test,delta.certwarden.test \
    -e CERTWARDEN_APISIX_SNIS=gamma.certwarden.test,delta.certwarden.test \
    -e CERTWARDEN_ETCD_LOCK_KEY=/locks/certwarden/2 \
    -e CERTWARDEN_APISIX_ADMIN_URL="$(cw_multi_domain_admin_url b 2)" ||
    return 1
  _cw_md_keep_log=$CW_E2E_RUN_DIR/cycles/md-preseed-keep.log
  cw_assert_no_cloudflare "$_cw_md_keep_log" || return 1
  cw_scenario_assert_no_acme "$_cw_md_keep_log" || return 1
  _cw_md_update_after=$(cw_cluster_ssl_update_time \
    "$CW_E2E_APISIX2_ADMIN_PORT" 2) || return 1
  [ "$_cw_md_update_after" = "$_cw_md_update_before" ] || {
    cw_fail "pre-seeded keep Cycle modified SSL resource 2"
    return 1
  }
  cw_multi_domain_assert_lock_clear /locks/certwarden/2 || return 1

  # 3. Threshold renewal on SSL resource 2 from Node c rotates only SSL 2.
  cw_multi_domain_run c md-set2-renew \
    gamma.certwarden.test,delta.certwarden.test /locks/certwarden/2 2 30 ||
    return 1
  _cw_md_renew_log=$CW_E2E_RUN_DIR/cycles/md-set2-renew.log
  cw_assert_no_cloudflare "$_cw_md_renew_log" || return 1
  cw_assert_acme_dns01_log "$_cw_md_renew_log" || return 1
  cw_scenario_wait_changed_ports multi-domain-ha renew2 \
    gamma.certwarden.test "$_cw_md_fp2_before" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" || return 1
  _cw_md_fp2_after=$(cw_multi_domain_converged_fp gamma.certwarden.test) ||
    return 1
  [ "$_cw_md_fp2_after" != "$_cw_md_fp2_before" ] || {
    cw_fail "SSL resource 2 did not rotate fingerprint"
    return 1
  }
  _cw_md_fp1_after=$(cw_multi_domain_converged_fp alpha.certwarden.test) ||
    return 1
  [ "$_cw_md_fp1_after" = "$_cw_md_fp1_before" ] || {
    cw_fail "renewing SSL resource 2 altered SSL resource 1"
    return 1
  }
  cw_record_issued 1 || return 1
  cw_record_issued 2 || return 1
  cw_assert_issued_fingerprint \
    "$CW_E2E_RUN_DIR/issued/2.json" "$_cw_md_fp2_after" || return 1
  cw_multi_domain_record_all_apisix 1
  cw_multi_domain_record_all_apisix 2
  cw_record_lock || true
  cw_cluster_record_etcd || true
  cw_multi_domain_assert_lock_clear /locks/certwarden/2 || return 1

  # Leave only SSL resource 1 / /certwarden/issued/1 so subsequent scenarios
  # on the same staged cluster (such as domain-expansion) do not reject SSL 2.
  cw_multi_domain_delete_resource 2 || return 1
  cw_wait_for "multi-domain SSL 2 cleanup" cw_multi_domain_ssl2_absent || return 1

  jq -n \
    --arg fp1 "$_cw_md_fp1_after" \
    --arg fp2_before "$_cw_md_fp2_before" \
    --arg fp2_after "$_cw_md_fp2_after" \
    --arg started_at "$_cw_md_started_at" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg topology "${CW_E2E_TOPOLOGY:-single-host-3-node-simulation}" \
    --argjson simulation "${CW_E2E_SIMULATION:-true}" \
    --argjson duration_seconds \
    "$(($(date +%s) - _cw_md_started_epoch))" \
    --argjson timeout_seconds "$_cw_md_timeout" \
    '{schema: 1, scenario: "multi-domain-ha", name: "multi-domain-ha",
      issue: 38, tier: "nightly", manual: true,
      topology: $topology, simulation: $simulation,
      result: "success", rc: 0,
      ssl1_sha256: $fp1,
      ssl2_before_sha256: $fp2_before,
      ssl2_after_sha256: $fp2_after,
      acme: true, dns01: true, started_at: $started_at,
      finished_at: $finished_at, duration_seconds: $duration_seconds,
      timeout_seconds: $timeout_seconds}' \
    > "$_cw_md_dir/result.json"
}
