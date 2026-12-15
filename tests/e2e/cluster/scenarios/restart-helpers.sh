#!/bin/sh
# restart-helpers.sh: extracted from restart-matrix.sh.
# Sourced by restart-matrix.sh; definitions only.

cw_scenario_restart_snapshot() {
  _cw_restart_snap_name=$1
  _cw_restart_snap_phase=$2
  _cw_restart_snap_dir=$(cw_scenario_path "$_cw_restart_snap_name")
  _cw_restart_snap_label=$_cw_restart_snap_name/$_cw_restart_snap_phase
  _cw_restart_snap_state=$_cw_restart_snap_dir/$_cw_restart_snap_phase
  mkdir -p "$_cw_restart_snap_state" || return 1

  cw_scenario_snapshot_issued "$_cw_restart_snap_label" || return 1
  cw_scenario_snapshot_ssl "$_cw_restart_snap_label" || return 1

  _cw_restart_snap_serving='{}'
  _cw_restart_snap_first=
  for _cw_restart_snap_spec in \
    "apisix1:$CW_E2E_APISIX1_SSL_PORT" \
    "apisix2:$CW_E2E_APISIX2_SSL_PORT" \
    "apisix3:$CW_E2E_APISIX3_SSL_PORT"
  do
    _cw_restart_snap_node=${_cw_restart_snap_spec%%:*}
    _cw_restart_snap_port=${_cw_restart_snap_spec#*:}
    _cw_restart_snap_fp=$(cw_scenario_serving_fingerprint \
      "$_cw_restart_snap_port" alpha.certwarden.test)
    if [ -z "$_cw_restart_snap_fp" ]; then
      cw_fail "$_cw_restart_snap_node has no serving Certificate"
      return 1
    fi
    if [ -z "$_cw_restart_snap_first" ]; then
      _cw_restart_snap_first=$_cw_restart_snap_fp
    elif [ "$_cw_restart_snap_fp" != "$_cw_restart_snap_first" ]; then
      cw_fail "$_cw_restart_snap_node serves a different Certificate"
      return 1
    fi
    _cw_restart_snap_serving=$(printf '%s' "$_cw_restart_snap_serving" |
      jq --arg node "$_cw_restart_snap_node" --arg fp "$_cw_restart_snap_fp" \
        '. + {($node): $fp}')
  done

  _cw_restart_snap_containers='{}'
  for _cw_restart_snap_service in \
    etcd1 etcd2 etcd3 apisix1 apisix2 apisix3
  do
    _cw_restart_snap_id=$(cw_service_container_id \
      "$_cw_restart_snap_service")
    if [ -z "$_cw_restart_snap_id" ]; then
      cw_fail "$_cw_restart_snap_service has no container"
      return 1
    fi
    _cw_restart_snap_containers=$(printf '%s' \
      "$_cw_restart_snap_containers" |
      jq --arg service "$_cw_restart_snap_service" \
        --arg id "$_cw_restart_snap_id" \
        '. + {($service): $id}')
  done

  _cw_restart_snap_volumes_names=$(cw_project_volumes) || return 1
  _cw_restart_snap_volumes=$(printf '%s\n' \
    "$_cw_restart_snap_volumes_names" |
    jq -Rsc 'split("\n") | map(select(length > 0))')
  _cw_restart_snap_lock=false
  if cw_assert_lock_clear; then
    _cw_restart_snap_lock=true
  fi
  _cw_restart_snap_issued=$(jq \
    '{recorded_at: (.recorded_at // 0),
      fullchain_sha256: (.fullchain_sha256 // ""),
      key_bytes: (.key_bytes // 0),
      fullchain_bytes: (.fullchain_bytes // 0),
      lease: (.lease // 0)}' \
    "$_cw_restart_snap_state/issued-1.json") || return 1
  _cw_restart_snap_ssl=$(jq -s '
    map({key: .node, value: {
      update_time: (.update_time // 0),
      cert_sha256: (.cert_sha256 // ""),
      snis: (.snis // [])
    }}) | from_entries
  ' "$_cw_restart_snap_state"/ssl-apisix*.json) || return 1

  jq -n \
    --arg name "$_cw_restart_snap_name" \
    --arg phase "$_cw_restart_snap_phase" \
    --arg observed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson serving "$_cw_restart_snap_serving" \
    --arg serving_first "$_cw_restart_snap_first" \
    --argjson issued "$_cw_restart_snap_issued" \
    --argjson ssl "$_cw_restart_snap_ssl" \
    --argjson containers "$_cw_restart_snap_containers" \
    --argjson volumes "$_cw_restart_snap_volumes" \
    --argjson lock_clear "$_cw_restart_snap_lock" \
    '{name: $name, phase: $phase, observed_at: $observed_at,
      serving: ($serving + {first: $serving_first}),
      issued: $issued, ssl: $ssl, containers: $containers,
      volumes: $volumes, lock_clear: $lock_clear}' \
    > "$_cw_restart_snap_state/snapshot.json"
}

cw_scenario_restart_assert_preserved() {
  _cw_restart_preserved_before=$1
  _cw_restart_preserved_after=$2
  if [ ! -f "$_cw_restart_preserved_before" ] ||
    [ ! -f "$_cw_restart_preserved_after" ]; then
    cw_fail "restart state snapshot is missing"
    return 1
  fi
  jq -e -n \
    --slurpfile before "$_cw_restart_preserved_before" \
    --slurpfile after "$_cw_restart_preserved_after" '
      def normalized:
        {
          serving: .serving.first,
          issued: (.issued | {
            recorded_at: (.recorded_at // 0),
            fullchain_sha256: (.fullchain_sha256 // ""),
            key_bytes: (.key_bytes // 0),
            fullchain_bytes: (.fullchain_bytes // 0)
          }),
          ssl: ((.ssl // {}) | to_entries | map({
            key: .key,
            value: {
              update_time: (.value.update_time // 0),
              cert_sha256: (.value.cert_sha256 // "")
            }
          }) | from_entries)
        };
      ($before[0] | normalized) as $b
      | ($after[0] | normalized) as $a
      | ($b.serving | length) > 0
        and $b == $a
        and ($after[0].lock_clear == true)
    ' > /dev/null || {
      cw_fail "fingerprint, issued copy, or SSL resource changed"
      return 1
    }
}

cw_scenario_restart_assert_containers_unchanged() {
  _cw_restart_same_before=$1
  _cw_restart_same_after=$2
  if [ ! -f "$_cw_restart_same_before" ] ||
    [ ! -f "$_cw_restart_same_after" ]; then
    cw_fail "restart container snapshot is missing"
    return 1
  fi
  jq -e -n \
    --slurpfile before "$_cw_restart_same_before" \
    --slurpfile after "$_cw_restart_same_after" '
      ($before[0].containers // {}) as $b
      | ($after[0].containers // {}) as $a
      | ($b | length) == 6
        and ($a | length) == 6
        and all($b | keys[];
          ($b[.] // "") != ""
          and ($a[.] // "") != ""
          and $b[.] == $a[.])
    ' > /dev/null || {
      cw_fail "process restart changed a container ID"
      return 1
    }
}

cw_scenario_restart_assert_containers_replaced() {
  _cw_restart_new_before=$1
  _cw_restart_new_after=$2
  if [ ! -f "$_cw_restart_new_before" ] ||
    [ ! -f "$_cw_restart_new_after" ]; then
    cw_fail "recreate container snapshot is missing"
    return 1
  fi
  jq -e -n \
    --slurpfile before "$_cw_restart_new_before" \
    --slurpfile after "$_cw_restart_new_after" '
      ($before[0].containers // {}) as $b
      | ($after[0].containers // {}) as $a
      | ($b | length) == 6
        and ($a | length) == 6
        and all($b | keys[];
          ($b[.] // "") != ""
          and ($a[.] // "") != ""
          and $b[.] != $a[.])
    ' > /dev/null || {
      cw_fail "volume-preserving recreate did not replace every container"
      return 1
    }
}

cw_scenario_restart_assert_reinitialized() {
  _cw_restart_reinit_before=$1
  _cw_restart_reinit_after=$2
  if [ ! -f "$_cw_restart_reinit_before" ] ||
    [ ! -f "$_cw_restart_reinit_after" ]; then
    cw_fail "reinitialization snapshot is missing"
    return 1
  fi
  jq -e -n \
    --slurpfile before "$_cw_restart_reinit_before" \
    --slurpfile after "$_cw_restart_reinit_after" '
      ($before[0].serving.first // "") as $bfp
      | ($after[0].serving.first // "") as $afp
      | ($before[0].issued.recorded_at // 0) as $brecorded
      | ($after[0].issued.recorded_at // 0) as $arecorded
      | ($bfp | length) > 0
        and ($afp | length) > 0
        and $bfp != $afp
        and ($brecorded | type) == "number"
        and ($arecorded | type) == "number"
        and $arecorded > $brecorded
        and ($after[0].lock_clear == true)
    ' > /dev/null || {
      cw_fail "volume deletion did not produce a fresh first issuance"
      return 1
    }
}

cw_scenario_restart_assert_volumes_preserved() {
  _cw_restart_vol_before=$1
  _cw_restart_vol_after=$2
  jq -e -n \
    --slurpfile before "$_cw_restart_vol_before" \
    --slurpfile after "$_cw_restart_vol_after" '
      ($before[0].volumes // []) as $b
      | ($after[0].volumes // []) as $a
      | ($b | length) > 0
        and (($b - $a) | length) == 0
    ' > /dev/null || {
      cw_fail "named volumes were not preserved"
      return 1
    }
}

cw_scenario_restart_keep() {
  _cw_restart_keep_name=$1
  _cw_restart_keep_node=$2
  _cw_restart_keep_expected=$3
  _cw_restart_keep_dir=$(cw_scenario_path "$_cw_restart_keep_name")
  _cw_restart_keep_phase=before-$_cw_restart_keep_node
  cw_scenario_state "$_cw_restart_keep_name" \
    "$_cw_restart_keep_phase" || return 1
  cw_scenario_keep_cycle \
    "$_cw_restart_keep_name" \
    "$_cw_restart_keep_name-keep-$_cw_restart_keep_node" \
    "$_cw_restart_keep_node" \
    "$_cw_restart_keep_dir/state/$_cw_restart_keep_phase.json" \
    "$_cw_restart_keep_expected"
}

cw_scenario_restart_finish() {
  _cw_restart_finish_name=$1
  _cw_restart_finish_timeout=$2
  _cw_restart_finish_started_at=$3
  _cw_restart_finish_started_epoch=$4
  _cw_restart_finish_rc=$5
  _cw_restart_finish_dir=$(cw_scenario_path "$_cw_restart_finish_name")
  _cw_restart_finish_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_restart_finish_epoch=$(date +%s)
  _cw_restart_finish_result=failure
  if [ "$_cw_restart_finish_rc" -eq 0 ]; then
    _cw_restart_finish_result=success
  fi
  _cw_restart_finish_details='{}'
  if [ -f "$_cw_restart_finish_dir/details.json" ]; then
    _cw_restart_finish_details=$(cat \
      "$_cw_restart_finish_dir/details.json")
  fi
  jq -n \
    --arg name "$_cw_restart_finish_name" \
    --argjson issue 23 \
    --argjson parent 14 \
    --arg tier nightly \
    --arg topology "$CW_E2E_TOPOLOGY" \
    --argjson simulation "$CW_E2E_SIMULATION" \
    --arg started_at "$_cw_restart_finish_started_at" \
    --arg finished_at "$_cw_restart_finish_at" \
    --argjson duration_seconds \
    "$((_cw_restart_finish_epoch - _cw_restart_finish_started_epoch))" \
    --argjson timeout_seconds "$_cw_restart_finish_timeout" \
    --arg result "$_cw_restart_finish_result" \
    --argjson rc "$_cw_restart_finish_rc" \
    --argjson details "$_cw_restart_finish_details" \
    '{schema: 1, scenario: $name, issue: $issue, parent: $parent,
      tier: $tier, manual: true, topology: $topology,
      simulation: $simulation, started_at: $started_at,
      finished_at: $finished_at, duration_seconds: $duration_seconds,
      timeout_seconds: $timeout_seconds, result: $result, rc: $rc}
      + $details' > "$_cw_restart_finish_dir/result.json"
  cw_scenario_event "$_cw_restart_finish_name" scenario-finished \
    "$(jq -cn --arg result "$_cw_restart_finish_result" \
      --argjson rc "$_cw_restart_finish_rc" \
      '{result: $result, rc: $rc}')"
}

cw_scenario_restart_execute() {
  _cw_restart_exec_name=$1
  _cw_restart_exec_timeout=$2
  _cw_restart_exec_fn=$3
  _cw_restart_exec_dir=$(cw_scenario_path "$_cw_restart_exec_name")
  mkdir -p "$_cw_restart_exec_dir" || return 1
  rm -f "$_cw_restart_exec_dir/details.json" \
    "$_cw_restart_exec_dir/result.json"
  _cw_restart_exec_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_restart_exec_started_epoch=$(date +%s)
  cw_scenario_event "$_cw_restart_exec_name" scenario-started \
    "$(jq -cn --arg name "$_cw_restart_exec_name" '{name: $name}')"
  _cw_restart_exec_rc=0
  # Every restart scenario starts from a healthy stack. This also recovers
  # an APISIX that exited while etcd was still forming quorum in a previous
  # simultaneous restart, without changing the lifecycle under test.
  cw_scenario_restore_services "$_cw_restart_exec_name" setup || _cw_restart_exec_rc=$?
  if [ "$_cw_restart_exec_rc" -eq 0 ]; then
    "$_cw_restart_exec_fn" "$_cw_restart_exec_name" ||
      _cw_restart_exec_rc=$?
  fi
  cw_scenario_restart_finish \
    "$_cw_restart_exec_name" \
    "$_cw_restart_exec_timeout" \
    "$_cw_restart_exec_started_at" \
    "$_cw_restart_exec_started_epoch" \
    "$_cw_restart_exec_rc"
  return "$_cw_restart_exec_rc"
}

# After a preserved-state restart, force a DNS-01 renewal on one Node and
# prove that the new Certificate converges to every APISIX endpoint.
cw_scenario_restart_renew() {
  _cw_restart_renew_name=$1
  _cw_restart_renew_node=$2
  _cw_restart_renew_old=$3
  _cw_restart_renew_sni=alpha.certwarden.test
  _cw_restart_renew_cycle="$_cw_restart_renew_name-renew-$_cw_restart_renew_node"
  cw_cluster_cycle "$_cw_restart_renew_node" \
    "$_cw_restart_renew_cycle" -e CERTWARDEN_RENEW_THRESHOLD_DAYS=30 \
    > /dev/null || return 1
  _cw_restart_renew_log=$CW_E2E_RUN_DIR/cycles/$_cw_restart_renew_cycle.log
  cw_assert_no_cloudflare "$_cw_restart_renew_log" > /dev/null || return 1
  cw_assert_acme_dns01_log "$_cw_restart_renew_log" || return 1
  cw_scenario_wait_changed_ports \
    "$_cw_restart_renew_name" post-restart-renewal \
    "$_cw_restart_renew_sni" "$_cw_restart_renew_old" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" > /dev/null || return 1
  _cw_restart_renew_new=$(cw_scenario_converged_fingerprint \
    "$_cw_restart_renew_sni" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT") || return 1
  [ -n "$_cw_restart_renew_new" ] || return 1
  [ "$_cw_restart_renew_new" != "$_cw_restart_renew_old" ] || {
    cw_fail "post-restart renewal did not change the fingerprint"
    return 1
  }
  cw_cluster_assert_converged \
    "$_cw_restart_renew_name-post-restart-renewal" \
    "$_cw_restart_renew_sni" \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_cluster_assert_ssl_snis 1 \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_cluster_assert_issued_namespace > /dev/null || return 1
  cw_assert_issued_copy 1 > /dev/null || return 1
  cw_assert_lock_clear > /dev/null || return 1
  cw_record_issued 1 > /dev/null || return 1
  cw_assert_issued_fingerprint \
    "$CW_E2E_RUN_DIR/issued/1.json" "$_cw_restart_renew_new" || return 1
  cw_record_lock > /dev/null || return 1
  cw_cluster_record_etcd > /dev/null || true
  cw_cluster_record_apisix_all > /dev/null || true
  printf '%s\n' "$_cw_restart_renew_new"
}
