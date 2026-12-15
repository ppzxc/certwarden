#!/bin/sh
# Cluster restart matrix (#23): process restart, volume-preserving container
# recreation, volume-deleting reinitialization, simultaneous full-stack
# restart, and dependency-ordered restart. Sourced by cluster/harness.sh.
#
# All lifecycle operations are external Docker Compose actions. The scenarios
# observe only the real run-cycle CLI, read-only etcd/Admin state, and the
# Certificates actually served by all three APISIX instances.

cw_scenario_cluster_restart_process() {
  cw_scenario_restart_execute \
    cluster-restart-process 300 cw_scenario_restart_process_body
}

cw_scenario_cluster_recreate_preserve() {
  cw_scenario_restart_execute \
    cluster-recreate-preserve 300 cw_scenario_recreate_preserve_body
}

cw_scenario_cluster_reinit_volumes() {
  cw_scenario_restart_execute \
    cluster-reinit-volumes 600 cw_scenario_reinit_volumes_body
}

cw_scenario_cluster_restart_simultaneous() {
  cw_scenario_restart_execute \
    cluster-restart-simultaneous 300 \
    cw_scenario_restart_simultaneous_body
}

cw_scenario_cluster_restart_ordered() {
  cw_scenario_restart_execute \
    cluster-restart-ordered 300 cw_scenario_restart_ordered_body
}

cw_scenario_restart_matrix() {
  _cw_restart_matrix_dir=$(cw_scenario_path restart-matrix)
  mkdir -p "$_cw_restart_matrix_dir" || return 1
  rm -f "$_cw_restart_matrix_dir/details.json" \
    "$_cw_restart_matrix_dir/result.json"
  _cw_restart_matrix_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_restart_matrix_started_epoch=$(date +%s)
  _cw_restart_matrix_rc=0
  for _cw_restart_matrix_name in \
    cluster-restart-process \
    cluster-recreate-preserve \
    cluster-restart-simultaneous \
    cluster-restart-ordered \
    cluster-reinit-volumes
  do
    _cw_restart_matrix_fn=$(printf '%s' "$_cw_restart_matrix_name" |
      tr '-' '_')
    "cw_scenario_$_cw_restart_matrix_fn" || {
      _cw_restart_matrix_rc=$?
      break
    }
  done
  jq -n '{scenarios: [
    "cluster-restart-process",
    "cluster-recreate-preserve",
    "cluster-restart-simultaneous",
    "cluster-restart-ordered",
    "cluster-reinit-volumes"
  ]}' > "$_cw_restart_matrix_dir/details.json"
  cw_scenario_restart_finish \
    restart-matrix 1800 \
    "$_cw_restart_matrix_started_at" \
    "$_cw_restart_matrix_started_epoch" \
    "$_cw_restart_matrix_rc"
  return "$_cw_restart_matrix_rc"
}
