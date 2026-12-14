#!/bin/sh
# Reusable, external-observation helpers for cluster failure scenarios.
# Sourced by cluster/harness.sh. Faults are injected only through Compose;
# assertions use the real run-cycle CLI and read-only Admin/etcd/serving views.

CW_E2E_SCENARIO_DIR=${CW_E2E_SCENARIO_DIR:-${CW_E2E_CLUSTER_DIR:-$CW_E2E_DIR/cluster}/scenarios}
export CW_E2E_SCENARIO_DIR

cw_scenario_path() {
  printf '%s/scenarios/%s\n' "$CW_E2E_RUN_DIR" "$1"
}

cw_scenario_init() {
  _cw_scenario_init_name=$1
  _cw_scenario_init_dir=$(cw_scenario_path "$_cw_scenario_init_name")
  mkdir -p "$_cw_scenario_init_dir/serving" \
    "$_cw_scenario_init_dir/dependencies" \
    "$_cw_scenario_init_dir/state"
  jq -n \
    --arg scenario "$_cw_scenario_init_name" \
    --arg started_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg topology "${CW_E2E_TOPOLOGY:-single-host-3-node-simulation}" \
    --argjson simulation "${CW_E2E_SIMULATION:-true}" \
    '{scenario: $scenario, issue: 19, tier: "nightly", manual: true,
      topology: $topology, simulation: $simulation, started_at: $started_at}' \
    > "$_cw_scenario_init_dir/scenario.json"
}

cw_scenario_fault() {
  _cw_scenario_fault_name=$1
  _cw_scenario_fault_action=$2
  _cw_scenario_fault_service=$3
  _cw_scenario_fault_rc=$4
  _cw_scenario_fault_started=${5:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}
  _cw_scenario_fault_finished=${6:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}
  _cw_scenario_fault_dir=$(cw_scenario_path "$_cw_scenario_fault_name")
  mkdir -p "$_cw_scenario_fault_dir"
  jq -n \
    --arg scenario "$_cw_scenario_fault_name" \
    --arg action "$_cw_scenario_fault_action" \
    --arg service "$_cw_scenario_fault_service" \
    --argjson rc "$_cw_scenario_fault_rc" \
    --arg started_at "$_cw_scenario_fault_started" \
    --arg finished_at "$_cw_scenario_fault_finished" \
    '{scenario: $scenario, mechanism: "docker compose", action: $action,
      service: $service, rc: $rc, started_at: $started_at,
      finished_at: $finished_at}' \
    >> "$_cw_scenario_fault_dir/faults.jsonl"
}

cw_scenario_probe_pebble() {
  curl --silent --fail --max-time "${CW_E2E_DEPENDENCY_PROBE_TIMEOUT:-5}" \
    --cacert "$CW_E2E_DIR/pebble.minica.pem" \
    "https://127.0.0.1:$CW_E2E_PEBBLE_PORT/dir" > /dev/null 2>&1
}

cw_scenario_probe_challtestsrv() {
  curl --silent --output /dev/null \
    --max-time "${CW_E2E_DEPENDENCY_PROBE_TIMEOUT:-5}" \
    "http://127.0.0.1:$CW_E2E_CHALLTESTSRV_HTTP_PORT/" > /dev/null 2>&1
}

cw_scenario_record_dependencies() {
  _cw_scenario_deps_name=$1
  _cw_scenario_deps_phase=$2
  _cw_scenario_deps_dir=$(cw_scenario_path "$_cw_scenario_deps_name")
  mkdir -p "$_cw_scenario_deps_dir/dependencies"
  _cw_scenario_deps_pebble=down
  if cw_scenario_probe_pebble; then
    _cw_scenario_deps_pebble=up
  fi
  _cw_scenario_deps_challtestsrv=down
  if cw_scenario_probe_challtestsrv; then
    _cw_scenario_deps_challtestsrv=up
  fi
  _cw_scenario_deps_etcd1=down
  if cw_cluster_etcd_health_port "$CW_E2E_ETCD1_PORT"; then
    _cw_scenario_deps_etcd1=up
  fi
  _cw_scenario_deps_etcd2=down
  if cw_cluster_etcd_health_port "$CW_E2E_ETCD2_PORT"; then
    _cw_scenario_deps_etcd2=up
  fi
  _cw_scenario_deps_etcd3=down
  if cw_cluster_etcd_health_port "$CW_E2E_ETCD3_PORT"; then
    _cw_scenario_deps_etcd3=up
  fi
  _cw_scenario_deps_apisix1=down
  if cw_cluster_check_apisix_one "$CW_E2E_APISIX1_ADMIN_PORT"; then
    _cw_scenario_deps_apisix1=up
  fi
  _cw_scenario_deps_apisix2=down
  if cw_cluster_check_apisix_one "$CW_E2E_APISIX2_ADMIN_PORT"; then
    _cw_scenario_deps_apisix2=up
  fi
  _cw_scenario_deps_apisix3=down
  if cw_cluster_check_apisix_one "$CW_E2E_APISIX3_ADMIN_PORT"; then
    _cw_scenario_deps_apisix3=up
  fi
  jq -n \
    --arg scenario "$_cw_scenario_deps_name" \
    --arg phase "$_cw_scenario_deps_phase" \
    --arg observed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg pebble "$_cw_scenario_deps_pebble" \
    --arg challtestsrv "$_cw_scenario_deps_challtestsrv" \
    --arg etcd1 "$_cw_scenario_deps_etcd1" \
    --arg etcd2 "$_cw_scenario_deps_etcd2" \
    --arg etcd3 "$_cw_scenario_deps_etcd3" \
    --arg apisix1 "$_cw_scenario_deps_apisix1" \
    --arg apisix2 "$_cw_scenario_deps_apisix2" \
    --arg apisix3 "$_cw_scenario_deps_apisix3" \
    --arg topology "${CW_E2E_TOPOLOGY:-single-host-3-node-simulation}" \
    --argjson simulation "${CW_E2E_SIMULATION:-true}" \
    '{scenario: $scenario, phase: $phase, observed_at: $observed_at,
      topology: $topology, simulation: $simulation,
      pebble: $pebble, challtestsrv: $challtestsrv,
      etcd: {etcd1: $etcd1, etcd2: $etcd2, etcd3: $etcd3},
      apisix: {apisix1: $apisix1, apisix2: $apisix2, apisix3: $apisix3}}' \
    > "$_cw_scenario_deps_dir/dependencies/$_cw_scenario_deps_phase.json"
}

cw_scenario_serving_fingerprint() {
  _cw_scenario_fp_port=$1
  _cw_scenario_fp_sni=$2
  _cw_scenario_fp_tmp=$CW_E2E_TMP/scenario-serving-$_cw_scenario_fp_port.pem
  _cw_scenario_fp=
  mkdir -p "$CW_E2E_TMP"
  if cw_cluster_fetch_cert "$_cw_scenario_fp_port" "$_cw_scenario_fp_sni" \
    "$_cw_scenario_fp_tmp" &&
    [ -s "$_cw_scenario_fp_tmp" ]; then
    _cw_scenario_fp=$(cw_fingerprint "$_cw_scenario_fp_tmp" 2> /dev/null || true)
  fi
  printf '%s\n' "$_cw_scenario_fp"
}

cw_scenario_fingerprint_is() {
  _cw_scenario_is_port=$1
  _cw_scenario_is_sni=$2
  _cw_scenario_is_want=$3
  _cw_scenario_is_fp=$(cw_scenario_serving_fingerprint \
    "$_cw_scenario_is_port" "$_cw_scenario_is_sni")
  [ -n "$_cw_scenario_is_fp" ] && [ "$_cw_scenario_is_fp" = "$_cw_scenario_is_want" ]
}

cw_scenario_fingerprint_changed() {
  _cw_scenario_changed_port=$1
  _cw_scenario_changed_sni=$2
  _cw_scenario_changed_old=$3
  _cw_scenario_changed_fp=$(cw_scenario_serving_fingerprint \
    "$_cw_scenario_changed_port" "$_cw_scenario_changed_sni")
  [ -n "$_cw_scenario_changed_fp" ] &&
    [ "$_cw_scenario_changed_fp" != "$_cw_scenario_changed_old" ]
}

cw_scenario_wait_fingerprint() {
  _cw_scenario_wait_fp_node=$1
  _cw_scenario_wait_fp_port=$2
  _cw_scenario_wait_fp_sni=$3
  _cw_scenario_wait_fp_want=$4
  cw_wait_for "APISIX $_cw_scenario_wait_fp_node serves $_cw_scenario_wait_fp_want" \
    cw_scenario_fingerprint_is \
    "$_cw_scenario_wait_fp_port" \
    "$_cw_scenario_wait_fp_sni" \
    "$_cw_scenario_wait_fp_want"
}

cw_scenario_wait_fingerprint_change() {
  _cw_scenario_wait_change_node=$1
  _cw_scenario_wait_change_port=$2
  _cw_scenario_wait_change_sni=$3
  _cw_scenario_wait_change_old=$4
  cw_wait_for "APISIX $_cw_scenario_wait_change_node replaces $_cw_scenario_wait_change_old" \
    cw_scenario_fingerprint_changed \
    "$_cw_scenario_wait_change_port" \
    "$_cw_scenario_wait_change_sni" \
    "$_cw_scenario_wait_change_old"
}

cw_scenario_serving_set_converged() {
  _cw_scenario_set_sni=$1
  _cw_scenario_set_want=$2
  shift 2
  _cw_scenario_set_first=
  for _cw_scenario_set_port in "$@"; do
    _cw_scenario_set_fp=$(cw_scenario_serving_fingerprint \
      "$_cw_scenario_set_port" "$_cw_scenario_set_sni")
    [ -n "$_cw_scenario_set_fp" ] || return 1
    if [ -z "$_cw_scenario_set_first" ]; then
      _cw_scenario_set_first=$_cw_scenario_set_fp
    else
      [ "$_cw_scenario_set_fp" = "$_cw_scenario_set_first" ] || return 1
    fi
  done
  [ -n "$_cw_scenario_set_first" ] &&
    [ "$_cw_scenario_set_first" = "$_cw_scenario_set_want" ]
}

cw_scenario_serving_set_changed() {
  _cw_scenario_set_sni=$1
  _cw_scenario_set_old=$2
  shift 2
  _cw_scenario_set_first=
  for _cw_scenario_set_port in "$@"; do
    _cw_scenario_set_fp=$(cw_scenario_serving_fingerprint \
      "$_cw_scenario_set_port" "$_cw_scenario_set_sni")
    [ -n "$_cw_scenario_set_fp" ] || return 1
    if [ -z "$_cw_scenario_set_first" ]; then
      _cw_scenario_set_first=$_cw_scenario_set_fp
    else
      [ "$_cw_scenario_set_fp" = "$_cw_scenario_set_first" ] || return 1
    fi
  done
  [ -n "$_cw_scenario_set_first" ] &&
    [ "$_cw_scenario_set_first" != "$_cw_scenario_set_old" ]
}

cw_scenario_wait_converged_ports() {
  _cw_scenario_wait_set_name=$1
  _cw_scenario_wait_set_phase=$2
  _cw_scenario_wait_set_sni=$3
  _cw_scenario_wait_set_want=$4
  shift 4
  cw_wait_for "APISIX set converges for $_cw_scenario_wait_set_name/$_cw_scenario_wait_set_phase" \
    cw_scenario_serving_set_converged \
    "$_cw_scenario_wait_set_sni" \
    "$_cw_scenario_wait_set_want" \
    "$@"
}

cw_scenario_wait_changed_ports() {
  _cw_scenario_wait_set_name=$1
  _cw_scenario_wait_set_phase=$2
  _cw_scenario_wait_set_sni=$3
  _cw_scenario_wait_set_old=$4
  shift 4
  cw_wait_for "APISIX set replaces $_cw_scenario_wait_set_old for $_cw_scenario_wait_set_name/$_cw_scenario_wait_set_phase" \
    cw_scenario_serving_set_changed \
    "$_cw_scenario_wait_set_sni" \
    "$_cw_scenario_wait_set_old" \
    "$@"
}

cw_scenario_record_serving() {
  _cw_scenario_serving_name=$1
  _cw_scenario_serving_phase=$2
  _cw_scenario_serving_node=$3
  _cw_scenario_serving_port=$4
  _cw_scenario_serving_sni=${5:-alpha.certwarden.test}
  _cw_scenario_serving_dir=$(cw_scenario_path "$_cw_scenario_serving_name")
  _cw_scenario_serving_tmp=$CW_E2E_TMP/$_cw_scenario_serving_name-$_cw_scenario_serving_phase-$_cw_scenario_serving_node.pem
  _cw_scenario_serving_fp=
  _cw_scenario_serving_ok=false
  _cw_scenario_serving_not_after=
  mkdir -p "$_cw_scenario_serving_dir/serving" "$CW_E2E_TMP"
  if cw_cluster_fetch_cert "$_cw_scenario_serving_port" \
    "$_cw_scenario_serving_sni" "$_cw_scenario_serving_tmp" &&
    [ -s "$_cw_scenario_serving_tmp" ]; then
    _cw_scenario_serving_ok=true
    _cw_scenario_serving_fp=$(cw_fingerprint \
      "$_cw_scenario_serving_tmp" 2> /dev/null || true)
    _cw_scenario_serving_not_after=$(openssl x509 \
      -in "$_cw_scenario_serving_tmp" -noout -enddate 2> /dev/null |
      sed 's/^notAfter=//' || true)
    cw_record_cert \
      "$_cw_scenario_serving_name-$_cw_scenario_serving_phase-$_cw_scenario_serving_node" \
      "$_cw_scenario_serving_tmp" || true
  fi
  jq -n \
    --arg scenario "$_cw_scenario_serving_name" \
    --arg phase "$_cw_scenario_serving_phase" \
    --arg node "$_cw_scenario_serving_node" \
    --arg sni "$_cw_scenario_serving_sni" \
    --arg observed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson serving "$_cw_scenario_serving_ok" \
    --arg sha256 "$_cw_scenario_serving_fp" \
    --arg not_after "$_cw_scenario_serving_not_after" \
    --arg topology "${CW_E2E_TOPOLOGY:-single-host-3-node-simulation}" \
    --argjson simulation "${CW_E2E_SIMULATION:-true}" \
    '{scenario: $scenario, phase: $phase, node: $node, sni: $sni,
      observed_at: $observed_at, serving: $serving, sha256: $sha256,
      not_after: $not_after, topology: $topology, simulation: $simulation}' \
    > "$_cw_scenario_serving_dir/serving/$_cw_scenario_serving_phase-$_cw_scenario_serving_node.json"
  [ "$_cw_scenario_serving_ok" = true ] && [ -n "$_cw_scenario_serving_fp" ]
}

cw_scenario_record_serving_all() {
  _cw_scenario_serving_all_name=$1
  _cw_scenario_serving_all_phase=$2
  _cw_scenario_serving_all_sni=${3:-alpha.certwarden.test}
  _cw_scenario_serving_all_rc=0
  for _cw_scenario_serving_all_spec in \
    "1:$CW_E2E_APISIX1_SSL_PORT" \
    "2:$CW_E2E_APISIX2_SSL_PORT" \
    "3:$CW_E2E_APISIX3_SSL_PORT"
  do
    _cw_scenario_serving_all_node=${_cw_scenario_serving_all_spec%%:*}
    _cw_scenario_serving_all_port=${_cw_scenario_serving_all_spec#*:}
    cw_scenario_record_serving \
      "$_cw_scenario_serving_all_name" \
      "$_cw_scenario_serving_all_phase" \
      "$_cw_scenario_serving_all_node" \
      "$_cw_scenario_serving_all_port" \
      "$_cw_scenario_serving_all_sni" || _cw_scenario_serving_all_rc=$?
  done
  return "$_cw_scenario_serving_all_rc"
}

cw_scenario_assert_serving_nodes() {
  _cw_scenario_assert_serving_name=$1
  _cw_scenario_assert_serving_phase=$2
  _cw_scenario_assert_serving_want=$3
  shift 3
  for _cw_scenario_assert_serving_node in "$@"; do
    _cw_scenario_assert_serving_file=$(cw_scenario_path \
      "$_cw_scenario_assert_serving_name")/serving/$_cw_scenario_assert_serving_phase-$_cw_scenario_assert_serving_node.json
    [ -f "$_cw_scenario_assert_serving_file" ] || {
      cw_fail "missing serving evidence for APISIX $_cw_scenario_assert_serving_node"
      return 1
    }
    jq -e --arg want "$_cw_scenario_assert_serving_want" '
      .serving == true and .sha256 == $want
    ' "$_cw_scenario_assert_serving_file" > /dev/null || {
      cw_fail "APISIX $_cw_scenario_assert_serving_node does not serve $_cw_scenario_assert_serving_want"
      return 1
    }
  done
}

cw_scenario_assert_not_serving() {
  _cw_scenario_assert_down_name=$1
  _cw_scenario_assert_down_phase=$2
  _cw_scenario_assert_down_node=$3
  _cw_scenario_assert_down_file=$(cw_scenario_path \
    "$_cw_scenario_assert_down_name")/serving/$_cw_scenario_assert_down_phase-$_cw_scenario_assert_down_node.json
  [ -f "$_cw_scenario_assert_down_file" ] || {
    cw_fail "missing stopped-serving evidence for APISIX $_cw_scenario_assert_down_node"
    return 1
  }
  jq -e '
    .serving == false and ((.sha256 // "") | length == 0)
  ' "$_cw_scenario_assert_down_file" > /dev/null || {
    cw_fail "APISIX $_cw_scenario_assert_down_node still serves a Certificate"
    return 1
  }
}

cw_scenario_assert_serving_all() {
  cw_scenario_assert_serving_nodes "$1" "$2" "$3" 1 2 3
}

cw_scenario_state() {
  _cw_scenario_state_name=$1
  _cw_scenario_state_phase=$2
  _cw_scenario_state_dir=$(cw_scenario_path "$_cw_scenario_state_name")
  mkdir -p "$_cw_scenario_state_dir/state"
  _cw_scenario_state_issued=$(cw_etcdctl get \
    /certwarden/issued/1 --print-value-only 2> /dev/null || true)
  if [ -n "$_cw_scenario_state_issued" ]; then
    _cw_scenario_state_key_hash=$(printf '%s' "$_cw_scenario_state_issued" |
      jq -rj '.key // empty' | sha256sum | awk '{print $1}')
    _cw_scenario_state_chain_hash=$(printf '%s' "$_cw_scenario_state_issued" |
      jq -r '.fullchain // empty' | openssl x509 -noout \
        -fingerprint -sha256 2> /dev/null | sed 's/^.*=//' || true)
    _cw_scenario_state_issued_json=$(printf '%s' \
      "$_cw_scenario_state_issued" | jq \
        --arg key_hash "$_cw_scenario_state_key_hash" \
        --arg chain_hash "$_cw_scenario_state_chain_hash" \
        '{present: true, recorded_at: (.recorded_at // 0),
        key_sha256: $key_hash,
        key_bytes: ((.key // "") | length),
        fullchain_sha256: $chain_hash,
        fullchain_bytes: ((.fullchain // "") | length)}')
  else
    _cw_scenario_state_issued_json='{"present":false}'
  fi
  _cw_scenario_state_ssl_json='{}'
  for _cw_scenario_state_spec in \
    "1:$CW_E2E_APISIX1_ADMIN_PORT" \
    "2:$CW_E2E_APISIX2_ADMIN_PORT" \
    "3:$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_scenario_state_node=${_cw_scenario_state_spec%%:*}
    _cw_scenario_state_port=${_cw_scenario_state_spec#*:}
    if _cw_scenario_state_body=$(cw_cluster_admin_request_for \
      "$_cw_scenario_state_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls/1 2> /dev/null); then
      _cw_scenario_state_cert_hash=$(printf '%s' \
        "$_cw_scenario_state_body" | jq -r '.value.cert // empty' |
        openssl x509 -noout -fingerprint -sha256 2> /dev/null |
        sed 's/^.*=//' || true)
      _cw_scenario_state_ssl_key_hash=$(printf '%s' \
        "$_cw_scenario_state_body" | jq -rj '.value.key // empty' |
        sha256sum | awk '{print $1}')
      _cw_scenario_state_one=$(printf '%s' "$_cw_scenario_state_body" | jq \
        --arg cert_hash "$_cw_scenario_state_cert_hash" \
        --arg key_hash "$_cw_scenario_state_ssl_key_hash" \
        '{present: true, reachable: true,
          update_time: (.value.update_time // 0),
          cert_sha256: $cert_hash, key_sha256: $key_hash}')
    else
      _cw_scenario_state_one='{"present":false,"reachable":false}'
    fi
    _cw_scenario_state_ssl_json=$(printf '%s' \
      "$_cw_scenario_state_ssl_json" |
      jq --arg node "$_cw_scenario_state_node" \
        --argjson state "$_cw_scenario_state_one" \
        '. + {($node): $state}')
  done
  _cw_scenario_state_lock=$(cw_etcdctl get \
    /locks/certwarden --print-value-only 2> /dev/null || true)
  if [ -n "$_cw_scenario_state_lock" ]; then
    _cw_scenario_state_lock_json=$(jq -n \
      --arg marker "$_cw_scenario_state_lock" \
      '{state: "held", marker: $marker}')
  else
    _cw_scenario_state_lock_json='{"state":"clear","marker":""}'
  fi
  jq -n \
    --arg scenario "$_cw_scenario_state_name" \
    --arg phase "$_cw_scenario_state_phase" \
    --arg observed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson issued "$_cw_scenario_state_issued_json" \
    --argjson ssl "$_cw_scenario_state_ssl_json" \
    --argjson lock "$_cw_scenario_state_lock_json" \
    --arg topology "${CW_E2E_TOPOLOGY:-single-host-3-node-simulation}" \
    --argjson simulation "${CW_E2E_SIMULATION:-true}" \
    '{scenario: $scenario, phase: $phase, observed_at: $observed_at,
      topology: $topology, simulation: $simulation,
      issued: $issued, ssl: $ssl, lock: $lock}' \
    > "$_cw_scenario_state_dir/state/$_cw_scenario_state_phase.json"
  cw_record_issued 1 || true
  cw_cluster_record_apisix_all || true
  cw_record_lock || true
}

cw_scenario_assert_unchanged() {
  _cw_scenario_unchanged_before=$1
  _cw_scenario_unchanged_after=$2
  [ -f "$_cw_scenario_unchanged_before" ] || {
    cw_fail "missing before-state evidence $_cw_scenario_unchanged_before"
    return 1
  }
  [ -f "$_cw_scenario_unchanged_after" ] || {
    cw_fail "missing after-state evidence $_cw_scenario_unchanged_after"
    return 1
  }
  jq -e -n \
    --slurpfile before "$_cw_scenario_unchanged_before" \
    --slurpfile after "$_cw_scenario_unchanged_after" '
      def normalized:
        {
          issued: (.issued | {
            present: (.present // false),
            recorded_at: (.recorded_at // 0),
            key_sha256: (.key_sha256 // ""),
            key_bytes: (.key_bytes // 0),
            fullchain_sha256: (.fullchain_sha256 // ""),
            fullchain_bytes: (.fullchain_bytes // 0)
          }),
          ssl: ((.ssl // {}) | to_entries | map({
            key: .key,
            value: {
              present: (.value.present // false),
              reachable: (.value.reachable // false),
              update_time: (.value.update_time // 0),
              cert_sha256: (.value.cert_sha256 // ""),
              key_sha256: (.value.key_sha256 // "")
            }
          }) | from_entries),
          lock: (.lock.state // "")
        };
      ($before[0] | normalized) == ($after[0] | normalized)
    ' > /dev/null || {
      cw_fail "issued copy, SSL resource, or lock changed across a failed Cycle"
      return 1
    }
}

cw_scenario_assert_no_acme_log() {
  _cw_scenario_no_acme_log=$1
  if [ ! -f "$_cw_scenario_no_acme_log" ]; then
    cw_fail "missing keep-Cycle log"
    return 1
  fi
  if grep -Eq 'dns_cf|dns_challtestsrv|acme\.sh|ACME_ACCOUNT_EMAIL|ACME_SERVER' \
    "$_cw_scenario_no_acme_log" 2> /dev/null; then
    cw_fail "ACME was invoked during a keep Cycle"
    return 1
  fi
}

cw_scenario_assert_dependency_failure() {
  _cw_scenario_dep_failure_name=$1
  _cw_scenario_dep_failure_log=$2
  [ -f "$_cw_scenario_dep_failure_log" ] || {
    cw_fail "missing failed Cycle log for $_cw_scenario_dep_failure_name"
    return 1
  }
  case $_cw_scenario_dep_failure_name in
    pebble)
      if ! grep -Eq 'Cannot init API.*pebble:14000' \
        "$_cw_scenario_dep_failure_log"; then
        cw_fail "forced renew did not fail at the Pebble CA endpoint"
        return 1
      fi
      ;;
    challtestsrv)
      if ! grep -Eqi \
        'challtestsrv.*(failed|refused|resolve|error)|(failed|refused|resolve|error).*challtestsrv' \
        "$_cw_scenario_dep_failure_log"; then
        cw_fail "forced renew did not fail at the challtestsrv DNS endpoint"
        return 1
      fi
      ;;
    *)
      cw_fail "unknown dependency failure $_cw_scenario_dep_failure_name"
      return 1
      ;;
  esac
}

cw_scenario_converged_fingerprint() {
  _cw_scenario_converged_sni=$1
  shift
  _cw_scenario_converged_first=
  for _cw_scenario_converged_port in "$@"; do
    _cw_scenario_converged_fp=$(cw_scenario_serving_fingerprint \
      "$_cw_scenario_converged_port" "$_cw_scenario_converged_sni")
    [ -n "$_cw_scenario_converged_fp" ] || return 1
    if [ -z "$_cw_scenario_converged_first" ]; then
      _cw_scenario_converged_first=$_cw_scenario_converged_fp
    else
      [ "$_cw_scenario_converged_fp" = \
        "$_cw_scenario_converged_first" ] || return 1
    fi
  done
  [ -n "$_cw_scenario_converged_first" ] || return 1
  printf '%s\n' "$_cw_scenario_converged_first"
}

cw_scenario_wait_converged() {
  _cw_scenario_wait_converged_name=$1
  _cw_scenario_wait_converged_phase=$2
  _cw_scenario_wait_converged_sni=$3
  shift 3
  cw_wait_for "all APISIX converge for $_cw_scenario_wait_converged_name/$_cw_scenario_wait_converged_phase" \
    cw_scenario_converged_fingerprint \
    "$_cw_scenario_wait_converged_sni" \
    "$@"
}

cw_scenario_ensure_base() {
  _cw_scenario_ensure_name=$1
  _cw_scenario_ensure_sni=${2:-alpha.certwarden.test}
  _cw_scenario_ensure_current=$(cw_scenario_converged_fingerprint \
    "$_cw_scenario_ensure_sni" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" 2> /dev/null || true)
  _cw_scenario_ensure_issued=$(cw_etcdctl get \
    /certwarden/issued/1 --print-value-only 2> /dev/null || true)
  if [ -n "$_cw_scenario_ensure_current" ] &&
    [ -n "$_cw_scenario_ensure_issued" ]; then
    cw_cluster_assert_issued_namespace || return 1
    cw_assert_issued_copy 1 || return 1
    cw_cluster_assert_single_ssl || return 1
    cw_assert_lock_clear || return 1
    return 0
  fi
  cw_assert_lock_clear || {
    cw_fail "cannot establish scenario baseline while the lock is held"
    return 1
  }
  cw_cluster_cycle a "$_cw_scenario_ensure_name-setup" \
    -e RENEW_THRESHOLD_DAYS=30 || return 1
  cw_assert_no_cloudflare \
    "$CW_E2E_RUN_DIR/cycles/$_cw_scenario_ensure_name-setup.log" || return 1
  cw_scenario_wait_converged "$_cw_scenario_ensure_name" setup \
    "$_cw_scenario_ensure_sni" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_issued_copy 1 || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_assert_lock_clear || return 1
  cw_scenario_record_serving_all "$_cw_scenario_ensure_name" setup \
    "$_cw_scenario_ensure_sni" || return 1
  cw_scenario_state "$_cw_scenario_ensure_name" setup || return 1
  cw_scenario_record_dependencies "$_cw_scenario_ensure_name" setup || return 1
}

cw_scenario_keep_cycle() {
  _cw_scenario_keep_name=$1
  _cw_scenario_keep_cycle_name=$2
  _cw_scenario_keep_node=$3
  _cw_scenario_keep_before=$4
  _cw_scenario_keep_expected=$5
  _cw_scenario_keep_dir=$(cw_scenario_path "$_cw_scenario_keep_name")
  _cw_scenario_keep_rc=0
  cw_cluster_cycle "$_cw_scenario_keep_node" \
    "$_cw_scenario_keep_cycle_name" \
    -e RENEW_THRESHOLD_DAYS=0 \
    -e ACME_ACCOUNT_EMAIL= \
    -e ACME_SERVER= \
    -e APISIX_ADMIN_KEY="$CW_E2E_VIEWER_KEY" || _cw_scenario_keep_rc=$?
  _cw_scenario_keep_log=$CW_E2E_RUN_DIR/cycles/$_cw_scenario_keep_cycle_name.log
  _cw_scenario_keep_no_acme=false
  if cw_scenario_assert_no_acme_log "$_cw_scenario_keep_log"; then
    _cw_scenario_keep_no_acme=true
  fi
  _cw_scenario_keep_lock=false
  if cw_assert_lock_clear; then
    _cw_scenario_keep_lock=true
  fi
  cw_scenario_state "$_cw_scenario_keep_name" \
    "$_cw_scenario_keep_cycle_name-after" || return 1
  _cw_scenario_keep_unchanged=false
  if cw_scenario_assert_unchanged "$_cw_scenario_keep_before" \
    "$_cw_scenario_keep_dir/state/$_cw_scenario_keep_cycle_name-after.json"; then
    _cw_scenario_keep_unchanged=true
  fi
  _cw_scenario_keep_serving=false
  if cw_scenario_wait_converged_ports \
    "$_cw_scenario_keep_name" "$_cw_scenario_keep_cycle_name" \
    alpha.certwarden.test "$_cw_scenario_keep_expected" \
    "$CW_E2E_APISIX1_SSL_PORT" \
    "$CW_E2E_APISIX2_SSL_PORT" \
    "$CW_E2E_APISIX3_SSL_PORT" &&
    cw_scenario_record_serving_all \
      "$_cw_scenario_keep_name" "$_cw_scenario_keep_cycle_name" &&
    cw_scenario_assert_serving_all \
      "$_cw_scenario_keep_name" "$_cw_scenario_keep_cycle_name" \
      "$_cw_scenario_keep_expected"; then
    _cw_scenario_keep_serving=true
  fi
  _cw_scenario_keep_result=failure
  if [ "$_cw_scenario_keep_rc" -eq 0 ] &&
    [ "$_cw_scenario_keep_no_acme" = true ] &&
    [ "$_cw_scenario_keep_lock" = true ] &&
    [ "$_cw_scenario_keep_unchanged" = true ] &&
    [ "$_cw_scenario_keep_serving" = true ]; then
    _cw_scenario_keep_result=success
  fi
  jq -n \
    --arg name "$_cw_scenario_keep_cycle_name" \
    --arg result "$_cw_scenario_keep_result" \
    --argjson cycle_rc "$_cw_scenario_keep_rc" \
    --argjson no_acme "$_cw_scenario_keep_no_acme" \
    --argjson lock_clear "$_cw_scenario_keep_lock" \
    --argjson state_unchanged "$_cw_scenario_keep_unchanged" \
    --argjson serving_unchanged "$_cw_scenario_keep_serving" \
    '{name: $name, result: $result, cycle_rc: $cycle_rc,
      acme_invoked: ($no_acme | not), lock_clear: $lock_clear,
      state_unchanged: $state_unchanged, serving_unchanged: $serving_unchanged}' \
    > "$_cw_scenario_keep_dir/state/$_cw_scenario_keep_cycle_name-result.json"
  [ "$_cw_scenario_keep_result" = success ]
}

cw_scenario_result() {
  _cw_scenario_result_name=$1
  _cw_scenario_result_value=$2
  _cw_scenario_result_extra=${3:-}
  [ -n "$_cw_scenario_result_extra" ] || _cw_scenario_result_extra='{}'
  if ! printf '%s' "$_cw_scenario_result_extra" | jq -e . > /dev/null 2>&1; then
    _cw_scenario_result_extra='{}'
  fi
  _cw_scenario_result_dir=$(cw_scenario_path "$_cw_scenario_result_name")
  mkdir -p "$_cw_scenario_result_dir"
  jq -n \
    --arg scenario "$_cw_scenario_result_name" \
    --arg result "$_cw_scenario_result_value" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg topology "${CW_E2E_TOPOLOGY:-single-host-3-node-simulation}" \
    --argjson simulation "${CW_E2E_SIMULATION:-true}" \
    --argjson extra "$_cw_scenario_result_extra" \
    '{schema: 1, scenario: $scenario, issue: 19, tier: "nightly",
      manual: true, topology: $topology, simulation: $simulation,
      result: $result, finished_at: $finished_at} + $extra' \
    > "$_cw_scenario_result_dir/result.json"
}

cw_scenario_restore_services() {
  _cw_scenario_restore_name=$1
  _cw_scenario_restore_phase=$2
  _cw_scenario_restore_dir=$(cw_scenario_path "$_cw_scenario_restore_name")
  mkdir -p "$_cw_scenario_restore_dir"
  _cw_scenario_restore_started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_scenario_restore_rc=0
  # A previous failed scenario may have left a dependency paused.
  cw_compose unpause etcd1 etcd2 etcd3 pebble challtestsrv \
    apisix1 apisix2 apisix3 \
    >> "$_cw_scenario_restore_dir/compose-faults.log" 2>&1 || true
  cw_compose start etcd1 etcd2 etcd3 pebble challtestsrv \
    apisix1 apisix2 apisix3 \
    >> "$_cw_scenario_restore_dir/compose-faults.log" 2>&1 ||
    _cw_scenario_restore_rc=$?
  cw_scenario_fault "$_cw_scenario_restore_name" start all \
    "$_cw_scenario_restore_rc" "$_cw_scenario_restore_started" \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  [ "$_cw_scenario_restore_rc" -eq 0 ] || return 1
  for _cw_scenario_restore_etcd in \
    "etcd1:$CW_E2E_ETCD1_PORT" \
    "etcd2:$CW_E2E_ETCD2_PORT" \
    "etcd3:$CW_E2E_ETCD3_PORT"
  do
    _cw_scenario_restore_etcd_name=${_cw_scenario_restore_etcd%%:*}
    _cw_scenario_restore_etcd_port=${_cw_scenario_restore_etcd#*:}
    cw_wait_for "$_cw_scenario_restore_etcd_name" \
      cw_cluster_etcd_health_port \
      "$_cw_scenario_restore_etcd_port" || return 1
  done
  cw_wait_for "etcd quorum" cw_cluster_check_quorum || return 1
  cw_wait_for Pebble cw_scenario_probe_pebble || return 1
  cw_wait_for challtestsrv cw_scenario_probe_challtestsrv || return 1
  for _cw_scenario_restore_apisix_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    cw_wait_for "APISIX Admin $_cw_scenario_restore_apisix_port" \
      cw_cluster_check_apisix_one \
      "$_cw_scenario_restore_apisix_port" || return 1
  done
  cw_scenario_record_dependencies \
    "$_cw_scenario_restore_name" "$_cw_scenario_restore_phase" || return 1
}

cw_scenario_failure_recovery() {
  cw_scenario_apisix_failure || return 1
  cw_scenario_ca_dns_failure || return 1
}
