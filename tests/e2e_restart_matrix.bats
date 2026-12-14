#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  CW_E2E_ROOT=$CERTWARDEN_ROOT
  CW_E2E_DIR=$CERTWARDEN_ROOT/tests/e2e
  CW_E2E_CLUSTER_DIR=$CW_E2E_DIR/cluster
  CW_E2E_SCENARIO_DIR=$CW_E2E_CLUSTER_DIR/scenarios
  CW_E2E_EVIDENCE_ROOT=$BATS_TEST_TMPDIR/evidence
  CW_E2E_STATE_DIR=$CW_E2E_EVIDENCE_ROOT/cluster-state
  CW_E2E_RUN_DIR=$CW_E2E_EVIDENCE_ROOT/cluster-test-run
  CW_E2E_RUN_ID=cluster-test-run
  CW_E2E_PROJECT=certwarden-e2e-cluster-test-run
  CW_E2E_TMP=$BATS_TEST_TMPDIR/tmp
  export CW_E2E_ROOT CW_E2E_DIR CW_E2E_CLUSTER_DIR CW_E2E_SCENARIO_DIR
  export CW_E2E_EVIDENCE_ROOT CW_E2E_STATE_DIR CW_E2E_RUN_DIR
  export CW_E2E_RUN_ID CW_E2E_PROJECT CW_E2E_TMP
  mkdir -p "$CW_E2E_RUN_DIR" "$CW_E2E_TMP" "$BATS_TEST_TMPDIR/bin"

  cat > "$BATS_TEST_TMPDIR/bin/docker" << 'EOF'
#!/bin/sh
printf 'docker %s\n' "$*" >> "$DOCKER_STUB_LOG"
exit 0
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/docker"
  DOCKER_STUB_LOG=$BATS_TEST_TMPDIR/docker.log
  export DOCKER_STUB_LOG
  : > "$DOCKER_STUB_LOG"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  export PATH

  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/e2e/cluster/harness.sh"
  cw_cluster_defaults
}

write_snapshot() {
  _snapshot_path=$1
  _snapshot_fp=$2
  _snapshot_recorded=$3
  _snapshot_update=$4
  _snapshot_container_suffix=$5
  jq -n \
    --arg fp "$_snapshot_fp" \
    --argjson recorded "$_snapshot_recorded" \
    --argjson update "$_snapshot_update" \
    --arg suffix "$_snapshot_container_suffix" \
    '{
      serving: {first: $fp, apisix1: $fp, apisix2: $fp, apisix3: $fp},
      issued: {
        recorded_at: $recorded,
        fullchain_sha256: $fp,
        key_bytes: 10,
        fullchain_bytes: 20
      },
      ssl: {
        apisix1: {update_time: $update, cert_sha256: $fp},
        apisix2: {update_time: $update, cert_sha256: $fp},
        apisix3: {update_time: $update, cert_sha256: $fp}
      },
      containers: {
        etcd1: ("etcd1-" + $suffix),
        etcd2: ("etcd2-" + $suffix),
        etcd3: ("etcd3-" + $suffix),
        apisix1: ("apisix1-" + $suffix),
        apisix2: ("apisix2-" + $suffix),
        apisix3: ("apisix3-" + $suffix)
      },
      volumes: ["etcd1-data", "etcd2-data", "etcd3-data"],
      lock_clear: true
    }' > "$_snapshot_path"
}

@test "restart matrix metadata covers five distinct cluster scenarios" {
  for name in \
    cluster-restart-process \
    cluster-recreate-preserve \
    cluster-reinit-volumes \
    cluster-restart-simultaneous \
    cluster-restart-ordered
  do
    metadata=$CW_E2E_SCENARIO_DIR/$name.tier.json
    [ -f "$metadata" ] || return 1
    run jq -e --arg name "$name" '
      .schema == 1
      and .scenario == $name
      and .issue == 23
      and .tier == "nightly"
      and .manual == true
      and .topology == "single-host-3-node-simulation"
      and .simulation == true
      and (.entrypoints | any(.[]; contains("run.sh drive")))
      and (.faults | type == "array" and length > 0)
      and (.assertions | type == "array" and length > 0)
    ' "$metadata"
    [ "$status" -eq 0 ] || return 1
  done
}

@test "restart-matrix aggregate metadata names every restart scenario" {
  metadata=$CW_E2E_SCENARIO_DIR/restart-matrix.tier.json
  [ -f "$metadata" ]
  run jq -e '
    .schema == 1
    and .scenario == "restart-matrix"
    and .issue == 23
    and .tier == "nightly"
    and .manual == true
    and (.entrypoints | any(.[]; contains("run.sh drive restart-matrix")))
    and (.scenarios | sort) == ([
      "cluster-restart-process",
      "cluster-recreate-preserve",
      "cluster-reinit-volumes",
      "cluster-restart-simultaneous",
      "cluster-restart-ordered"
    ] | sort)
  ' "$metadata"
  [ "$status" -eq 0 ]
}

@test "cluster harness loads the restart scenarios and drive entrypoint" {
  for function_name in \
    cw_scenario_cluster_restart_process \
    cw_scenario_cluster_recreate_preserve \
    cw_scenario_cluster_reinit_volumes \
    cw_scenario_cluster_restart_simultaneous \
    cw_scenario_cluster_restart_ordered \
    cw_scenario_restart_matrix
  do
    run command -v "$function_name"
    [ "$status" -eq 0 ] || return 1
  done

  run "$CERTWARDEN_ROOT/tests/e2e/cluster/run.sh" help
  [ "$status" -eq 0 ]
  case $output in
    *restart-matrix*) ;;
    *) return 1 ;;
  esac
  grep -q 'restart-matrix) cw_cmd_restart_matrix' \
    "$CERTWARDEN_ROOT/tests/e2e/cluster/run.sh"
  grep -q '"cw_scenario_$_cw_restart_matrix_fn"' \
    "$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios/restart-matrix.sh"
}

@test "PR all does not run the nightly restart matrix" {
  : > "$BATS_TEST_TMPDIR/drive-calls"
  cw_drive_one() { printf '%s\n' "$1" >> "$BATS_TEST_TMPDIR/drive-calls"; }
  cw_feature_cluster_contention() { return 0; }
  cw_feature_cluster_keep() { return 0; }
  cw_feature_cluster_contexts() { return 0; }
  cw_feature_cluster_renewal() { return 0; }
  cw_feature_cluster_propagation() { return 0; }
  cw_scenario_etcd_one_member_down() { return 0; }

  run cw_feature_all

  [ "$status" -eq 0 ]
  ! grep -q 'restart-matrix' "$BATS_TEST_TMPDIR/drive-calls"
  ! grep -q 'cluster-restart' "$BATS_TEST_TMPDIR/drive-calls"
  ! grep -q 'etcd-quorum-nightly' "$BATS_TEST_TMPDIR/drive-calls"
}

@test "preserved state requires the same fingerprint, issued copy, and SSL state" {
  before=$BATS_TEST_TMPDIR/before.json
  after=$BATS_TEST_TMPDIR/after.json
  write_snapshot "$before" fp-a 100 200 old
  write_snapshot "$after" fp-a 100 200 old

  run cw_scenario_restart_assert_preserved "$before" "$after"
  [ "$status" -eq 0 ]

  write_snapshot "$after" fp-b 100 200 old
  run cw_scenario_restart_assert_preserved "$before" "$after"
  [ "$status" -ne 0 ]

  write_snapshot "$after" fp-a 101 200 old
  run cw_scenario_restart_assert_preserved "$before" "$after"
  [ "$status" -ne 0 ]

  write_snapshot "$after" fp-a 100 201 old
  run cw_scenario_restart_assert_preserved "$before" "$after"
  [ "$status" -ne 0 ]
}

@test "container replacement is distinct from process restart" {
  before=$BATS_TEST_TMPDIR/before.json
  after=$BATS_TEST_TMPDIR/after.json
  write_snapshot "$before" fp-a 100 200 old
  write_snapshot "$after" fp-a 100 200 old

  run cw_scenario_restart_assert_containers_unchanged "$before" "$after"
  [ "$status" -eq 0 ]
  run cw_scenario_restart_assert_containers_replaced "$before" "$after"
  [ "$status" -ne 0 ]

  write_snapshot "$after" fp-a 100 200 new
  run cw_scenario_restart_assert_containers_unchanged "$before" "$after"
  [ "$status" -ne 0 ]
  run cw_scenario_restart_assert_containers_replaced "$before" "$after"
  [ "$status" -eq 0 ]
}

@test "volume-deleting reinitialization requires a new fingerprint and issuance time" {
  before=$BATS_TEST_TMPDIR/before.json
  after=$BATS_TEST_TMPDIR/after.json
  write_snapshot "$before" fp-a 100 200 old
  write_snapshot "$after" fp-b 101 201 new

  run cw_scenario_restart_assert_reinitialized "$before" "$after"
  [ "$status" -eq 0 ]

  write_snapshot "$after" fp-a 101 201 new
  run cw_scenario_restart_assert_reinitialized "$before" "$after"
  [ "$status" -ne 0 ]

  write_snapshot "$after" fp-b 100 201 new
  run cw_scenario_restart_assert_reinitialized "$before" "$after"
  [ "$status" -ne 0 ]
}
