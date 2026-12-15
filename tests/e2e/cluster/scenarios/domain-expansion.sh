#!/bin/sh
# Domain expansion: start with one Domain set name, then add a second name
# through a forced DNS-01 renewal and verify the single SSL resource and all
# three APISIX serving endpoints converge on the expanded Certificate.

cw_scenario_cluster_domain_state_empty() {
  _cw_domain_empty_issued=$(cw_etcdctl get --prefix \
    /certwarden/issued --keys-only 2> /dev/null | sed '/^$/d') || return 1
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
      ((.list // []) | length) == 0
    ' > /dev/null || return 1
  done
  cw_assert_lock_clear
}

cw_scenario_cluster_domain_state_reset() {
  for _cw_domain_reset_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_domain_reset_json=$(cw_cluster_admin_request_for \
      "$_cw_domain_reset_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls) || return 1
    for _cw_domain_reset_id in $(printf '%s' "$_cw_domain_reset_json" |
      jq -r '.list[]? | (.value.id // .id // empty)'); do
      [ -n "$_cw_domain_reset_id" ] || continue
      cw_cluster_admin_delete_for \
        "$_cw_domain_reset_port" "$CW_E2E_ADMIN_KEY" \
        "/apisix/admin/ssls/$_cw_domain_reset_id" > /dev/null
    done
  done
  for _cw_domain_reset_key in $(cw_etcdctl get --prefix \
    /certwarden/issued --keys-only 2> /dev/null || true); do
    [ -n "$_cw_domain_reset_key" ] || continue
    cw_etcdctl del "$_cw_domain_reset_key" > /dev/null 2>&1 || true
  done
  cw_wait_for "domain state reset" cw_scenario_cluster_domain_state_empty
}

cw_scenario_cluster_domain_expansion() {
  _cw_domain_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_domain_started_epoch=$(date +%s)
  _cw_domain_timeout=${CW_E2E_FEATURE_TIMEOUT_SECONDS:-300}
  _cw_domain_sni=alpha.certwarden.test
  cw_scenario_cluster_domain_state_reset || return 1

  cw_cluster_cycle a domain-initial \
    -e DOMAINS=alpha.certwarden.test \
    -e APISIX_SNIS=alpha.certwarden.test || return 1
  cw_assert_no_cloudflare \
    "$CW_E2E_RUN_DIR/cycles/domain-initial.log" || return 1
  cw_cluster_assert_converged domain-initial \
    "$_cw_domain_sni" "$_cw_domain_sni" || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_lock_clear || return 1
  for _cw_domain_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_domain_initial_ssl=$(cw_cluster_admin_request_for \
      "$_cw_domain_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls/1) || return 1
    printf '%s' "$_cw_domain_initial_ssl" | jq -e '
      .value.snis == ["alpha.certwarden.test"]
    ' > /dev/null || {
      cw_fail "initial SSL resource does not contain only alpha"
      return 1
    }
  done
  _cw_domain_before_fp=$(cw_scenario_converged_fingerprint \
    "$_cw_domain_sni" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT") || return 1
  [ -n "$_cw_domain_before_fp" ] || return 1

  cw_cluster_cycle b domain-expand \
    -e DOMAINS=alpha.certwarden.test,beta.certwarden.test \
    -e APISIX_SNIS=alpha.certwarden.test,beta.certwarden.test \
    -e RENEW_THRESHOLD_DAYS=30 || return 1
  _cw_domain_expand_log=$CW_E2E_RUN_DIR/cycles/domain-expand.log
  cw_assert_no_cloudflare "$_cw_domain_expand_log" || return 1
  grep -q 'Cert success' "$_cw_domain_expand_log" || {
    cw_fail "domain expansion did not complete ACME issuance"
    return 1
  }
  grep -Eq 'dns_challtestsrv|Adding TXT value' \
    "$_cw_domain_expand_log" || {
      cw_fail "domain expansion did not use DNS-01"
      return 1
    }
  cw_cluster_wait_fingerprint_change \
    "$_cw_domain_before_fp" "$_cw_domain_sni" || return 1
  cw_cluster_assert_converged domain-expansion \
    "$_cw_domain_sni" \
    alpha.certwarden.test beta.certwarden.test || return 1
  for _cw_domain_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_domain_expanded_ssl=$(cw_cluster_admin_request_for \
      "$_cw_domain_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls/1) || return 1
    printf '%s' "$_cw_domain_expanded_ssl" | jq -e '
      .value.snis == ["alpha.certwarden.test", "beta.certwarden.test"]
    ' > /dev/null || {
      cw_fail "expanded SSL resource does not contain both domains"
      return 1
    }
  done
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
  cw_record_lock
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true
  _cw_domain_dir=$(cw_scenario_path domain-expansion)
  mkdir -p "$_cw_domain_dir"
  jq -n \
    --arg before "$_cw_domain_before_fp" \
    --arg after "$_cw_domain_after_fp" \
    --arg started_at "$_cw_domain_started_at" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson duration_seconds \
    "$(($(date +%s) - _cw_domain_started_epoch))" \
    --argjson timeout_seconds "$_cw_domain_timeout" \
    '{name: "domain-expansion", result: "success", rc: 0,
      before_domains: ["alpha.certwarden.test"],
      after_domains: ["alpha.certwarden.test", "beta.certwarden.test"],
      before_sha256: $before, after_sha256: $after,
      acme: true, dns01: true, started_at: $started_at,
      finished_at: $finished_at, duration_seconds: $duration_seconds,
      timeout_seconds: $timeout_seconds}' \
    > "$_cw_domain_dir/result.json"
}
