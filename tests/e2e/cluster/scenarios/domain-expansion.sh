#!/bin/sh
# Domain expansion: start with one Domain set name, then add a second name
# through a forced DNS-01 renewal and verify the single SSL resource and all
# three APISIX serving endpoints converge on the expanded Certificate.

cw_scenario_cluster_domain_state_empty() {
  _cw_domain_empty_issued=$(cw_etcdctl get --prefix \
    /certwarden/issued --keys-only 2> /dev/null) || return 1
  _cw_domain_empty_issued=$(printf '%s\n' "$_cw_domain_empty_issued" |
    sed '/^$/d')
  [ -z "$_cw_domain_empty_issued" ] || return 1
  for _cw_domain_empty_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_domain_empty_json=$(cw_cluster_admin_request_for \
      "$_cw_domain_empty_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls) || return 1
    printf '%s' "$_cw_domain_empty_json" | jq -e '
      (.list | type) == "array" and (.list | length) == 0
    ' > /dev/null || return 1
  done
  cw_assert_lock_clear
}

cw_scenario_cluster_domain_state_cleanup() {
  _cw_domain_cleanup_has_ssl=false
  for _cw_domain_cleanup_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_domain_cleanup_json=$(cw_cluster_admin_request_for \
      "$_cw_domain_cleanup_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls) || return 1
    _cw_domain_cleanup_ids=$(printf '%s' "$_cw_domain_cleanup_json" |
      jq -er '
        if ((.list // null) | type) != "array" then error("missing SSL list")
        else (.list[]? | (.value.id // .id // empty) | tostring) end
      ') || {
        cw_fail "could not parse SSL resource list on Admin port $_cw_domain_cleanup_port"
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
    for _cw_domain_cleanup_port in \
      "$CW_E2E_APISIX1_ADMIN_PORT" \
      "$CW_E2E_APISIX2_ADMIN_PORT" \
      "$CW_E2E_APISIX3_ADMIN_PORT"
    do
      _cw_domain_cleanup_code=$(cw_cluster_admin_delete_for \
        "$_cw_domain_cleanup_port" "$CW_E2E_ADMIN_KEY" \
        /apisix/admin/ssls/1)
      case $_cw_domain_cleanup_code in
        200 | 204 | 404) ;;
        *)
          cw_fail "failed to delete SSL resource 1 on Admin port $_cw_domain_cleanup_port (HTTP $_cw_domain_cleanup_code)"
          return 1
          ;;
      esac
    done
  fi
  if [ "$_cw_domain_cleanup_has_issued" = true ]; then
    cw_etcdctl del /certwarden/issued/1 > /dev/null 2>&1 || {
      cw_fail "failed to delete issued copy 1"
      return 1
    }
  fi
  cw_wait_for "domain state cleanup" cw_scenario_cluster_domain_state_empty
}

cw_scenario_cluster_domain_expansion() {
  _cw_domain_dir=$(cw_scenario_path domain-expansion)
  mkdir -p "$_cw_domain_dir"
  rm -f "$_cw_domain_dir/result.json"
  _cw_domain_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_domain_started_epoch=$(date +%s)
  _cw_domain_timeout=${CW_E2E_FEATURE_TIMEOUT_SECONDS:-300}
  _cw_domain_sni=alpha.certwarden.test
  cw_scenario_cluster_domain_state_cleanup || return 1

  cw_cluster_cycle a domain-initial \
    -e CERTWARDEN_DOMAINS=alpha.certwarden.test \
    -e CERTWARDEN_APISIX_SNIS=alpha.certwarden.test || return 1
  _cw_domain_initial_log=$CW_E2E_RUN_DIR/cycles/domain-initial.log
  cw_assert_no_cloudflare "$_cw_domain_initial_log" || return 1
  cw_assert_acme_dns01_log "$_cw_domain_initial_log" || return 1
  for _cw_domain_initial_spec in \
    "1:$CW_E2E_APISIX1_SSL_PORT" \
    "2:$CW_E2E_APISIX2_SSL_PORT" \
    "3:$CW_E2E_APISIX3_SSL_PORT"
  do
    _cw_domain_initial_node=${_cw_domain_initial_spec%%:*}
    _cw_domain_initial_port=${_cw_domain_initial_spec#*:}
    cw_cluster_wait_cert_without \
      "$_cw_domain_initial_port" \
      "$_cw_domain_sni" \
      beta.certwarden.test \
      "$CW_E2E_TMP/domain-initial-apisix$_cw_domain_initial_node.pem" ||
      return 1
  done
  cw_cluster_assert_converged domain-initial \
    "$_cw_domain_sni" "$_cw_domain_sni" || return 1
  for _cw_domain_node in 1 2 3; do
    cw_assert_not_domain \
      "$CW_E2E_TMP/domain-initial-apisix$_cw_domain_node.pem" \
      beta.certwarden.test || return 1
  done
  cw_cluster_assert_single_ssl || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_lock_clear || return 1
  cw_cluster_assert_ssl_snis 1 alpha.certwarden.test || return 1
  _cw_domain_before_fp=$(cw_scenario_converged_fingerprint \
    "$_cw_domain_sni" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT") || return 1
  [ -n "$_cw_domain_before_fp" ] || return 1

  cw_cluster_cycle b domain-expand \
    -e CERTWARDEN_DOMAINS=alpha.certwarden.test,beta.certwarden.test \
    -e CERTWARDEN_APISIX_SNIS=alpha.certwarden.test,beta.certwarden.test \
    -e CERTWARDEN_RENEW_THRESHOLD_DAYS=30 || return 1
  _cw_domain_expand_log=$CW_E2E_RUN_DIR/cycles/domain-expand.log
  cw_assert_no_cloudflare "$_cw_domain_expand_log" || return 1
  cw_assert_acme_dns01_log "$_cw_domain_expand_log" || return 1
  cw_cluster_wait_fingerprint_change \
    "$_cw_domain_before_fp" "$_cw_domain_sni" || return 1
  cw_cluster_assert_converged domain-expansion \
    "$_cw_domain_sni" \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_cluster_assert_ssl_snis 1 \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_lock_clear || return 1
  _cw_domain_after_fp=$(cw_scenario_converged_fingerprint \
    "$_cw_domain_sni" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT") || return 1
  [ -n "$_cw_domain_after_fp" ] || return 1
  [ "$_cw_domain_after_fp" != "$_cw_domain_before_fp" ] || {
    cw_fail "domain expansion did not change the serving Certificate"
    return 1
  }
  cw_record_issued 1 || return 1
  _cw_domain_issued_fp=$(jq -er '.fullchain_sha256 // empty' \
    "$CW_E2E_RUN_DIR/issued/1.json") || return 1
  cw_assert_issued_fingerprint \
    "$CW_E2E_RUN_DIR/issued/1.json" "$_cw_domain_after_fp" || return 1
  cw_record_lock
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true
  _cw_domain_dir=$(cw_scenario_path domain-expansion)
  mkdir -p "$_cw_domain_dir"
  jq -n \
    --arg before "$_cw_domain_before_fp" \
    --arg after "$_cw_domain_after_fp" \
    --arg issued "$_cw_domain_issued_fp" \
    --arg started_at "$_cw_domain_started_at" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg topology "${CW_E2E_TOPOLOGY:-single-host-3-node-simulation}" \
    --argjson simulation "${CW_E2E_SIMULATION:-true}" \
    --argjson duration_seconds \
    "$(($(date +%s) - _cw_domain_started_epoch))" \
    --argjson timeout_seconds "$_cw_domain_timeout" \
    '{schema: 1, scenario: "domain-expansion", name: "domain-expansion",
      issue: 14, tier: "nightly", manual: true,
      topology: $topology, simulation: $simulation,
      result: "success", rc: 0,
      before_domains: ["alpha.certwarden.test"],
      after_domains: ["alpha.certwarden.test", "beta.certwarden.test"],
      before_sha256: $before, after_sha256: $after,
      issued_fullchain_sha256: $issued,
      acme: true, dns01: true, started_at: $started_at,
      finished_at: $finished_at, duration_seconds: $duration_seconds,
      timeout_seconds: $timeout_seconds}' \
    > "$_cw_domain_dir/result.json"
}
