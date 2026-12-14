#!/bin/sh
# Shared helpers for reusable cluster scenarios.
# Sourced by cluster/harness.sh after the base and cluster harness functions.

cw_cluster_scenario_dir() {
  _cw_scenario_dir=$CW_E2E_RUN_DIR/scenarios/$1
  mkdir -p "$_cw_scenario_dir"
  printf '%s\n' "$_cw_scenario_dir"
}

# The contention winner cannot be the keep or renewal Node, so the three
# roles always cover all three Nodes.
cw_cluster_scenario_roles_write() {
  _cw_roles_leader=$1
  case $_cw_roles_leader in
    a)
      _cw_roles_keep=b
      _cw_roles_renew=c
      ;;
    b)
      _cw_roles_keep=c
      _cw_roles_renew=a
      ;;
    c)
      _cw_roles_keep=a
      _cw_roles_renew=b
      ;;
    *)
      cw_fail "unknown contention leader $_cw_roles_leader"
      return 1
      ;;
  esac
  _cw_roles_dir=$(cw_cluster_scenario_dir contention) || return 1
  {
    printf 'CW_E2E_CONTENTION_LEADER=%s\n' \
      "$(cw_sh_quote "$_cw_roles_leader")"
    printf 'CW_E2E_KEEP_NODE=%s\n' "$(cw_sh_quote "$_cw_roles_keep")"
    printf 'CW_E2E_RENEW_NODE=%s\n' "$(cw_sh_quote "$_cw_roles_renew")"
  } > "$_cw_roles_dir/roles.env"
  jq -n \
    --arg leader "$_cw_roles_leader" \
    --arg keep "$_cw_roles_keep" \
    --arg renew "$_cw_roles_renew" \
    '{leader: $leader, keep: $keep, renew: $renew}' \
    > "$_cw_roles_dir/roles.json"
}

cw_cluster_scenario_roles_load() {
  _cw_roles_file=$CW_E2E_RUN_DIR/scenarios/contention/roles.env
  [ -f "$_cw_roles_file" ] || return 1
  # shellcheck disable=SC1090
  . "$_cw_roles_file"
  export CW_E2E_CONTENTION_LEADER CW_E2E_KEEP_NODE CW_E2E_RENEW_NODE
}

# Start one Cycle per Node behind a gate, then wait for every Cycle.
# The runner is called as: runner NODE CYCLE_NAME
cw_cluster_cycle_concurrent() {
  _cw_concurrent_group=$1
  _cw_concurrent_runner=$2
  shift 2
  _cw_concurrent_dir=$CW_E2E_TMP/$_cw_concurrent_group
  _cw_concurrent_gate=$_cw_concurrent_dir/start
  _cw_concurrent_rc=0
  mkdir -p "$_cw_concurrent_dir"
  rm -f "$_cw_concurrent_gate"
  for _cw_concurrent_node in "$@"; do
    (
      _cw_concurrent_wait=0
      while [ ! -f "$_cw_concurrent_gate" ]; do
        _cw_concurrent_wait=$((_cw_concurrent_wait + 1))
        if [ "$_cw_concurrent_wait" -gt 600 ]; then
          exit 99
        fi
        sleep 0.05
      done
      "$_cw_concurrent_runner" \
        "$_cw_concurrent_node" \
        "$_cw_concurrent_group-$_cw_concurrent_node"
    ) > "$_cw_concurrent_dir/$_cw_concurrent_node.console" 2>&1 &
    printf '%s\n' "$!" \
      > "$_cw_concurrent_dir/$_cw_concurrent_node.pid"
  done
  : > "$_cw_concurrent_gate"
  for _cw_concurrent_node in "$@"; do
    _cw_concurrent_pid=$(cat \
      "$_cw_concurrent_dir/$_cw_concurrent_node.pid")
    if wait "$_cw_concurrent_pid"; then
      :
    else
      _cw_concurrent_rc=1
    fi
  done
  return "$_cw_concurrent_rc"
}

cw_scenario_log_has_acme() {
  grep -q 'Cert success\.' "$1"
}

cw_scenario_log_has_dns01() {
  grep -q 'Adding TXT value:' "$1"
}

cw_scenario_log_has_occupied() {
  grep -q '점유' "$1"
}

cw_scenario_assert_no_acme() {
  if grep -Eq 'Cert success\.|Adding TXT value:|Using CA:' "$1"; then
    cw_fail "Cycle unexpectedly invoked ACME"
    return 1
  fi
}

# A keep Cycle must not be able to issue or write. Reuse the single-Node
# no-ACME/read-only Admin wrapper so an accidental renew or Admin write
# fails closed instead of silently changing the Certificate.
cw_cluster_cycle_keep() {
  _cw_cluster_keep_node=$1
  _cw_cluster_keep_name=$2
  shift 2
  CW_E2E_CERTWARDEN_SERVICE=certwarden-$_cw_cluster_keep_node
  export CW_E2E_CERTWARDEN_SERVICE
  cw_run_cycle_keep "$_cw_cluster_keep_name" "$@"
}

# Preserve per-scenario state that later scenarios and collect would
# otherwise overwrite. Issued metadata and APISIX Admin records are
# already redacted; no private key material is copied.
cw_cluster_scenario_record_state() {
  _cw_scenario_state_name=$1
  _cw_scenario_state_dir=$(cw_cluster_scenario_dir \
    "$_cw_scenario_state_name") || return 1
  _cw_scenario_state_rc=0
  cw_record_issued 1 || _cw_scenario_state_rc=1
  if [ -f "$CW_E2E_RUN_DIR/issued/1.json" ]; then
    cp "$CW_E2E_RUN_DIR/issued/1.json" \
      "$_cw_scenario_state_dir/issued.json"
  else
    _cw_scenario_state_rc=1
  fi
  cw_record_lock || _cw_scenario_state_rc=1
  if [ -f "$CW_E2E_RUN_DIR/locks/certwarden.json" ]; then
    cp "$CW_E2E_RUN_DIR/locks/certwarden.json" \
      "$_cw_scenario_state_dir/lock.json"
  else
    _cw_scenario_state_rc=1
  fi
  cw_cluster_record_apisix_all || _cw_scenario_state_rc=1
  for _cw_scenario_state_node in 1 2 3; do
    if [ -f "$CW_E2E_RUN_DIR/apisix/ssl-1-apisix$_cw_scenario_state_node.json" ]; then
      cp "$CW_E2E_RUN_DIR/apisix/ssl-1-apisix$_cw_scenario_state_node.json" \
        "$_cw_scenario_state_dir/apisix$_cw_scenario_state_node.json"
    else
      _cw_scenario_state_rc=1
    fi
  done
  return "$_cw_scenario_state_rc"
}

# Capture all three serving endpoints into a scenario evidence directory.
cw_cluster_scenario_snapshot() {
  _cw_snap_name=$1
  _cw_snap_sni=$2
  _cw_snap_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_snap_name
  _cw_snap_tmp_prefix=$(printf '%s' "$_cw_snap_name" | tr '/' '-')
  _cw_snap_rc=0
  mkdir -p "$_cw_snap_dir" "$CW_E2E_TMP"
  for _cw_snap_spec in \
    "1:$CW_E2E_APISIX1_SSL_PORT" \
    "2:$CW_E2E_APISIX2_SSL_PORT" \
    "3:$CW_E2E_APISIX3_SSL_PORT"
  do
    _cw_snap_node=${_cw_snap_spec%%:*}
    _cw_snap_port=${_cw_snap_spec#*:}
    _cw_snap_pem=$CW_E2E_TMP/scenario-$_cw_snap_tmp_prefix-$_cw_snap_node.pem
    if _cw_snap_fp=$(cw_cluster_serving_fingerprint \
      "$_cw_snap_port" "$_cw_snap_sni" "$_cw_snap_pem") &&
      [ -n "$_cw_snap_fp" ]; then
      cp "$_cw_snap_pem" "$_cw_snap_dir/apisix$_cw_snap_node.pem"
      jq -n --arg node "$_cw_snap_node" --arg fp "$_cw_snap_fp" \
        '{node: $node, present: true, sha256: $fp}' \
        > "$_cw_snap_dir/fingerprint-$_cw_snap_node.json"
    else
      jq -n --arg node "$_cw_snap_node" \
        '{node: $node, present: false, sha256: ""}' \
        > "$_cw_snap_dir/fingerprint-$_cw_snap_node.json"
      _cw_snap_rc=1
    fi
  done
  jq -s \
    --arg sni "$_cw_snap_sni" \
    --arg captured_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{sni: $sni, captured_at: $captured_at, fingerprints: .}' \
    "$_cw_snap_dir"/fingerprint-?.json \
    > "$_cw_snap_dir/fingerprints.json"
  return "$_cw_snap_rc"
}

cw_cluster_scenario_fingerprint_of() {
  jq -er '
    [.fingerprints[].sha256] | unique
    | if length == 1 and .[0] != "" then .[0]
      else error("serving fingerprints are not converged") end
  ' "$1/fingerprints.json"
}

cw_cluster_scenario_assert_snapshot_converged() {
  jq -e '
    (.fingerprints | length) == 3
    and (all(.fingerprints[];
      .present == true and ((.sha256 | length) > 0)))
    and (([.fingerprints[].sha256] | unique | length) == 1)
  ' "$1/fingerprints.json" > /dev/null || {
    cw_fail "APISIX serving Certificates did not converge"
    return 1
  }
}

cw_cluster_scenario_assert_snapshot_no_old() {
  jq -e --arg old "$2" \
    'all(.fingerprints[]; .sha256 != $old)' \
    "$1/fingerprints.json" > /dev/null || {
      cw_fail "an APISIX serving endpoint still has the old Certificate"
      return 1
    }
}

# Bounded state convergence: every APISIX must serve the same new
# fingerprint. Polling is bounded; there is no fixed settle sleep.
cw_cluster_wait_fingerprint_change() {
  _cw_wait_fp_old=$1
  _cw_wait_fp_sni=$2
  _cw_wait_fp_limit=${CW_E2E_CONVERGE_LIMIT:-90}
  _cw_wait_fp_i=0
  mkdir -p "$CW_E2E_TMP"
  while :; do
    _cw_wait_fp_first=
    _cw_wait_fp_ok=1
    for _cw_wait_fp_spec in \
      "1:$CW_E2E_APISIX1_SSL_PORT" \
      "2:$CW_E2E_APISIX2_SSL_PORT" \
      "3:$CW_E2E_APISIX3_SSL_PORT"
    do
      _cw_wait_fp_node=${_cw_wait_fp_spec%%:*}
      _cw_wait_fp_port=${_cw_wait_fp_spec#*:}
      _cw_wait_fp_pem=$CW_E2E_TMP/wait-fingerprint-$_cw_wait_fp_node.pem
      if _cw_wait_fp=$(cw_cluster_serving_fingerprint \
        "$_cw_wait_fp_port" "$_cw_wait_fp_sni" "$_cw_wait_fp_pem") &&
        [ -n "$_cw_wait_fp" ] &&
        [ "$_cw_wait_fp" != "$_cw_wait_fp_old" ]; then
        if [ -z "$_cw_wait_fp_first" ]; then
          _cw_wait_fp_first=$_cw_wait_fp
        elif [ "$_cw_wait_fp" != "$_cw_wait_fp_first" ]; then
          _cw_wait_fp_ok=0
          break
        fi
      else
        _cw_wait_fp_ok=0
        break
      fi
    done
    [ "$_cw_wait_fp_ok" -eq 1 ] && return 0
    _cw_wait_fp_i=$((_cw_wait_fp_i + 1))
    if [ "$_cw_wait_fp_i" -gt "$_cw_wait_fp_limit" ]; then
      cw_fail "APISIX serving Certificates did not converge to a new fingerprint"
      return 1
    fi
    sleep 1
  done
}
