#!/bin/sh
# Three-Node single-host cluster E2E stages and evidence helpers.
# Sourced by cluster/run.sh. Reuses tests/e2e/harness.sh primitives.

CW_E2E_ROOT=${CW_E2E_ROOT:-$(CDPATH='' cd -- "$(dirname "$0")/../../.." && pwd)}
CW_E2E_DIR=${CW_E2E_DIR:-$CW_E2E_ROOT/tests/e2e}
CW_E2E_CLUSTER_DIR=${CW_E2E_CLUSTER_DIR:-$CW_E2E_DIR/cluster}
CW_E2E_COMPOSE_FILE=${CW_E2E_COMPOSE_FILE:-$CW_E2E_CLUSTER_DIR/compose.yml}
CW_E2E_EVIDENCE_ROOT=${CW_E2E_EVIDENCE_ROOT:-$CW_E2E_ROOT/.e2e-evidence}
CW_E2E_STATE_DIR=${CW_E2E_STATE_DIR:-$CW_E2E_EVIDENCE_ROOT/cluster-state}
CW_E2E_RUN_POINTER=${CW_E2E_RUN_POINTER:-$CW_E2E_EVIDENCE_ROOT/cluster-current}
CW_E2E_RUN_PREFIX=${CW_E2E_RUN_PREFIX:-cluster-}
CW_E2E_SCENARIO_DIR=${CW_E2E_SCENARIO_DIR:-$CW_E2E_CLUSTER_DIR/scenarios}
CW_E2E_TOPOLOGY=${CW_E2E_TOPOLOGY:-single-host-3-node-simulation}
CW_E2E_SIMULATION=${CW_E2E_SIMULATION:-true}
export CW_E2E_ROOT CW_E2E_DIR CW_E2E_CLUSTER_DIR CW_E2E_COMPOSE_FILE
export CW_E2E_EVIDENCE_ROOT CW_E2E_STATE_DIR CW_E2E_RUN_POINTER
export CW_E2E_RUN_PREFIX CW_E2E_SCENARIO_DIR CW_E2E_TOPOLOGY CW_E2E_SIMULATION

cw_cluster_defaults() {
  CW_E2E_PEBBLE_PORT=${CW_E2E_PEBBLE_PORT:-34000}
  CW_E2E_PEBBLE_MGMT_PORT=${CW_E2E_PEBBLE_MGMT_PORT:-35000}
  CW_E2E_CHALLTESTSRV_DNS_PORT=${CW_E2E_CHALLTESTSRV_DNS_PORT:-38053}
  CW_E2E_CHALLTESTSRV_HTTP_PORT=${CW_E2E_CHALLTESTSRV_HTTP_PORT:-38055}
  CW_E2E_ETCD1_PORT=${CW_E2E_ETCD1_PORT:-32379}
  CW_E2E_ETCD2_PORT=${CW_E2E_ETCD2_PORT:-32380}
  CW_E2E_ETCD3_PORT=${CW_E2E_ETCD3_PORT:-32381}
  CW_E2E_APISIX1_ADMIN_PORT=${CW_E2E_APISIX1_ADMIN_PORT:-39180}
  CW_E2E_APISIX2_ADMIN_PORT=${CW_E2E_APISIX2_ADMIN_PORT:-39181}
  CW_E2E_APISIX3_ADMIN_PORT=${CW_E2E_APISIX3_ADMIN_PORT:-39182}
  CW_E2E_APISIX1_SSL_PORT=${CW_E2E_APISIX1_SSL_PORT:-39443}
  CW_E2E_APISIX2_SSL_PORT=${CW_E2E_APISIX2_SSL_PORT:-39444}
  CW_E2E_APISIX3_SSL_PORT=${CW_E2E_APISIX3_SSL_PORT:-39445}
  CW_E2E_ETCD_PORT=$CW_E2E_ETCD1_PORT
  CW_E2E_APISIX_ADMIN_PORT=$CW_E2E_APISIX1_ADMIN_PORT
  CW_E2E_APISIX_SSL_PORT=$CW_E2E_APISIX1_SSL_PORT
  export CW_E2E_PEBBLE_PORT CW_E2E_PEBBLE_MGMT_PORT
  export CW_E2E_CHALLTESTSRV_DNS_PORT CW_E2E_CHALLTESTSRV_HTTP_PORT
  export CW_E2E_ETCD1_PORT CW_E2E_ETCD2_PORT CW_E2E_ETCD3_PORT
  export CW_E2E_APISIX1_ADMIN_PORT CW_E2E_APISIX2_ADMIN_PORT
  export CW_E2E_APISIX3_ADMIN_PORT
  export CW_E2E_APISIX1_SSL_PORT CW_E2E_APISIX2_SSL_PORT
  export CW_E2E_APISIX3_SSL_PORT
  export CW_E2E_ETCD_PORT CW_E2E_APISIX_ADMIN_PORT CW_E2E_APISIX_SSL_PORT
}

cw_cluster_defaults

# shellcheck disable=SC1091
. "$CW_E2E_DIR/harness.sh"

cw_state_write_extra() {
  printf 'CW_E2E_ETCD1_PORT=%s\n' "$(cw_sh_quote "$CW_E2E_ETCD1_PORT")"
  printf 'CW_E2E_ETCD2_PORT=%s\n' "$(cw_sh_quote "$CW_E2E_ETCD2_PORT")"
  printf 'CW_E2E_ETCD3_PORT=%s\n' "$(cw_sh_quote "$CW_E2E_ETCD3_PORT")"
  printf 'CW_E2E_APISIX1_ADMIN_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX1_ADMIN_PORT")"
  printf 'CW_E2E_APISIX2_ADMIN_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX2_ADMIN_PORT")"
  printf 'CW_E2E_APISIX3_ADMIN_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX3_ADMIN_PORT")"
  printf 'CW_E2E_APISIX1_SSL_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX1_SSL_PORT")"
  printf 'CW_E2E_APISIX2_SSL_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX2_SSL_PORT")"
  printf 'CW_E2E_APISIX3_SSL_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX3_SSL_PORT")"
}

cw_state_load_extra() {
  cw_cluster_defaults
}

cw_manifest_extra() {
  jq -n \
    --arg etcd1 "$CW_E2E_ETCD1_PORT" \
    --arg etcd2 "$CW_E2E_ETCD2_PORT" \
    --arg etcd3 "$CW_E2E_ETCD3_PORT" \
    --arg admin1 "$CW_E2E_APISIX1_ADMIN_PORT" \
    --arg admin2 "$CW_E2E_APISIX2_ADMIN_PORT" \
    --arg admin3 "$CW_E2E_APISIX3_ADMIN_PORT" \
    --arg ssl1 "$CW_E2E_APISIX1_SSL_PORT" \
    --arg ssl2 "$CW_E2E_APISIX2_SSL_PORT" \
    --arg ssl3 "$CW_E2E_APISIX3_SSL_PORT" \
    '{
      cluster: {
        certwarden_services: ["certwarden-a", "certwarden-b", "certwarden-c"],
        etcd_members: ["etcd1", "etcd2", "etcd3"],
        apisix_instances: ["apisix1", "apisix2", "apisix3"],
        etcd_client_ports: [$etcd1, $etcd2, $etcd3],
        apisix_admin_ports: [$admin1, $admin2, $admin3],
        apisix_ssl_ports: [$ssl1, $ssl2, $ssl3],
        shared: {
          etcd_endpoints: "http://etcd1:2379,http://etcd2:2379,http://etcd3:2379",
          lock_key: "/locks/certwarden",
          issued_prefix: "/certwarden/issued",
          ssl_id: "1"
        },
        simulation_note: "single-host Docker Compose simulation; not real three-host proof"
      }
    }'
}

# shellcheck source=tests/e2e/cluster/lib/topology.sh
. "$CW_E2E_CLUSTER_DIR/lib/topology.sh"
# shellcheck source=tests/e2e/cluster/lib/serving.sh
. "$CW_E2E_CLUSTER_DIR/lib/serving.sh"
# shellcheck source=tests/e2e/cluster/lib/features.sh
. "$CW_E2E_CLUSTER_DIR/lib/features.sh"

# One-shot restart matrix: up, doctor, drive the #23 matrix, collect, down.
# Evidence is preserved by cw_all_exit through cw_cmd_down.
cw_cmd_restart_matrix() {
  CW_E2E_ALL_ACTIVE=1
  CW_E2E_ALL_OWNS=0
  CW_E2E_ALL_COMMAND=restart-matrix
  export CW_E2E_ALL_ACTIVE CW_E2E_ALL_OWNS CW_E2E_ALL_COMMAND
  trap cw_all_exit EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  _cw_restart_matrix_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_restart_matrix_started_epoch=$(date +%s)
  _cw_restart_matrix_rc=0
  cw_cmd_up --new || _cw_restart_matrix_rc=$?
  if [ "$_cw_restart_matrix_rc" -eq 0 ]; then
    cw_doctor || _cw_restart_matrix_rc=$?
  fi
  if [ "$_cw_restart_matrix_rc" -eq 0 ]; then
    cw_cmd_drive restart-matrix || _cw_restart_matrix_rc=$?
  fi
  if [ "${CW_E2E_ALL_OWNS:-0}" = 1 ]; then
    cw_cmd_collect || true
  fi
  _cw_restart_matrix_finished_epoch=$(date +%s)
  cw_security_gate "$_cw_restart_matrix_rc" || _cw_restart_matrix_rc=$?
  if [ "${CW_E2E_ALL_OWNS:-0}" = 1 ] && cw_run_metadata_owned &&
    [ -d "$CW_E2E_RUN_DIR" ]; then
    jq -n \
      --arg command restart-matrix \
      --arg started_at "$_cw_restart_matrix_started_at" \
      --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --argjson duration_seconds \
      "$((_cw_restart_matrix_finished_epoch - _cw_restart_matrix_started_epoch))" \
      --argjson timeout_seconds \
      "${CW_E2E_RESTART_MATRIX_TIMEOUT_SECONDS:-1800}" \
      --argjson rc "$_cw_restart_matrix_rc" \
      '{command: $command, started_at: $started_at,
        finished_at: $finished_at,
        duration_seconds: $duration_seconds,
        timeout_seconds: $timeout_seconds,
        result: (if $rc == 0 then "success" else "failure" end),
        rc: $rc}' > "$CW_E2E_RUN_DIR/restart-matrix-run.json"
  fi
  exit "$_cw_restart_matrix_rc"
}

# Nightly/manual full matrix: #18 PR core, #19 failure recovery, #20
# interruption scenarios, #21 quorum matrix, and #23 restart matrix.
cw_cmd_nightly() {
  CW_E2E_ALL_ACTIVE=1
  CW_E2E_ALL_OWNS=0
  CW_E2E_ALL_COMMAND=nightly
  export CW_E2E_ALL_ACTIVE CW_E2E_ALL_OWNS CW_E2E_ALL_COMMAND
  trap cw_all_exit EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  _cw_nightly_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_nightly_started_epoch=$(date +%s)
  _cw_nightly_include_manual=${CW_E2E_NIGHTLY_INCLUDE_MANUAL:-0}
  case $_cw_nightly_include_manual in
    0 | 1) ;;
    *)
      cw_fail "CW_E2E_NIGHTLY_INCLUDE_MANUAL must be 0 or 1"
      return 2
      ;;
  esac
  _cw_nightly_rc=0
  cw_cmd_up --new || _cw_nightly_rc=$?
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_doctor || _cw_nightly_rc=$?
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_cmd_drive all || _cw_nightly_rc=$?
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_cmd_drive failure-recovery || _cw_nightly_rc=$?
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    if [ "$_cw_nightly_include_manual" = 1 ]; then
      cw_cmd_scenario all || _cw_nightly_rc=$?
    else
      cw_cmd_scenario nightly || _cw_nightly_rc=$?
    fi
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_cmd_drive etcd-quorum-nightly || _cw_nightly_rc=$?
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_cmd_drive restart-matrix || _cw_nightly_rc=$?
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_cmd_drive domain-expansion || _cw_nightly_rc=$?
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_cmd_drive multi-domain-ha || _cw_nightly_rc=$?
  fi
  if [ "${CW_E2E_ALL_OWNS:-0}" = 1 ]; then
    cw_cmd_collect || true
  fi
  _cw_nightly_finished_epoch=$(date +%s)
  cw_security_gate "$_cw_nightly_rc" || _cw_nightly_rc=$?
  if [ "${CW_E2E_ALL_OWNS:-0}" = 1 ] && cw_run_metadata_owned &&
    [ -d "$CW_E2E_RUN_DIR" ]; then
    jq -n \
      --arg command nightly \
      --arg started_at "$_cw_nightly_started_at" \
      --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --argjson duration_seconds \
      "$((_cw_nightly_finished_epoch - _cw_nightly_started_epoch))" \
      --argjson timeout_seconds \
      "${CW_E2E_NIGHTLY_TIMEOUT_SECONDS:-3600}" \
      --argjson manual_scenarios "$_cw_nightly_include_manual" \
      --argjson rc "$_cw_nightly_rc" \
      '{command: $command, started_at: $started_at,
        finished_at: $finished_at,
        duration_seconds: $duration_seconds,
        timeout_seconds: $timeout_seconds,
        manual_scenarios: ($manual_scenarios == 1),
        result: (if $rc == 0 then "success" else "failure" end),
        rc: $rc}' > "$CW_E2E_RUN_DIR/nightly-run.json"
  fi
  exit "$_cw_nightly_rc"
}

cw_cluster_scenario_names() {
  case ${1:-} in
    all)
      jq -r '.scenarios[].name' \
        "$CW_E2E_CLUSTER_DIR/scenarios/metadata.json"
      ;;
    nightly | manual)
      jq -r --arg tier "$1" \
        '.scenarios[] | select(.tier == $tier) | .name' \
        "$CW_E2E_CLUSTER_DIR/scenarios/metadata.json"
      ;;
    *)
      return 2
      ;;
  esac
}

cw_cmd_scenario() {
  cw_manager_lock_acquire || return 1
  _cw_cmd_scenario_outer_rc=0
  cw_cmd_scenario_locked "$@" || _cw_cmd_scenario_outer_rc=$?
  cw_manager_lock_release
  return "$_cw_cmd_scenario_outer_rc"
}

cw_cmd_scenario_locked() {
  if [ "$#" -eq 0 ]; then
    cw_fail "usage: run.sh scenario <name|all|nightly|manual>" || true
    return 2
  fi
  case $1 in
    all | nightly | manual)
      if [ "$#" -ne 1 ]; then
        cw_fail "usage: run.sh scenario <name|all|nightly|manual>" || true
        return 2
      fi
      _cw_scenario_names=$(cw_cluster_scenario_names "$1") || return 2
      ;;
    *)
      _cw_scenario_names=$*
      ;;
  esac
  for _cw_scenario_name in $_cw_scenario_names; do
    case $_cw_scenario_name in
      '' | *[!a-z0-9-]*)
        cw_fail "invalid scenario name $_cw_scenario_name" || true
        return 2
        ;;
    esac
    if [ ! -x "$CW_E2E_CLUSTER_DIR/scenarios/$_cw_scenario_name.sh" ]; then
      cw_fail "unknown scenario $_cw_scenario_name" || true
      return 2
    fi
  done
  if ! cw_run_open; then
    cw_fail "no staged run; call up first"
    return 1
  fi
  if [ "${CW_E2E_STARTED:-0}" != 1 ]; then
    # shellcheck disable=SC2153 # CW_E2E_RUN_ID is assigned by cw_run_open.
    cw_fail "run $CW_E2E_RUN_ID is not up"
    return 1
  fi
  _cw_scenario_rc=0
  for _cw_scenario_name in $_cw_scenario_names; do
    _cw_scenario_rc=0
    "$CW_E2E_CLUSTER_DIR/scenarios/$_cw_scenario_name.sh" ||
      _cw_scenario_rc=$?
    if [ "$_cw_scenario_rc" -ne 0 ]; then
      break
    fi
  done
  _cw_scenario_scrub_rc=0
  cw_scrub_evidence || _cw_scenario_scrub_rc=$?
  if [ "$_cw_scenario_rc" -eq 0 ] && [ "$_cw_scenario_scrub_rc" -ne 0 ]; then
    _cw_scenario_rc=$_cw_scenario_scrub_rc
  fi
  cw_manifest_write "$_cw_scenario_rc" scenario || _cw_scenario_rc=$?
  cw_security_gate "$_cw_scenario_rc" || _cw_scenario_rc=$?
  return "$_cw_scenario_rc"
}

# Nightly/manual failure scenarios (#19). Loaded after the core harness so
# scenario modules can reuse its staging, Cycle, and evidence primitives.
# Issue #20 entry scripts are executable scenarios, not sourceable modules;
# skip them and the #20 helper files so they never run at source time.
cw_cluster_load_scenarios() {
  for _cw_scenario_file in \
    "$CW_E2E_CLUSTER_DIR"/scenarios/common.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/fingerprint.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/contention.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/renewal.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/etcd-quorum.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/apisix-failure.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/ca-dns-failure.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/domain-expansion.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/multi-domain-ha.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/restart-helpers.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/restart-bodies.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/restart-matrix.sh
  do
    [ -f "$_cw_scenario_file" ] || continue
    # shellcheck disable=SC1090
    . "$_cw_scenario_file"
  done
}

cw_cluster_load_scenarios
