#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  CW_E2E_ROOT=$CERTWARDEN_ROOT
  CW_E2E_DIR=$CERTWARDEN_ROOT/tests/e2e
  CW_E2E_EVIDENCE_ROOT=$BATS_TEST_TMPDIR/evidence
  CW_E2E_STATE_DIR=$CW_E2E_EVIDENCE_ROOT/cluster-state
  CW_E2E_RUN_DIR=$CW_E2E_EVIDENCE_ROOT/cluster-test-run
  CW_E2E_RUN_ID=cluster-test-run
  CW_E2E_PROJECT=certwarden-e2e-cluster-test-run
  export CW_E2E_ROOT CW_E2E_DIR CW_E2E_EVIDENCE_ROOT CW_E2E_STATE_DIR
  export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT
  CW_E2E_TMP=$BATS_TEST_TMPDIR/tmp
  export CW_E2E_TMP
  mkdir -p "$CW_E2E_RUN_DIR" "$CW_E2E_TMP" "$BATS_TEST_TMPDIR/bin"

  cat >"$BATS_TEST_TMPDIR/bin/docker" <<'EOF'
#!/bin/sh
printf 'docker %s\n' "$*" >> "$DOCKER_STUB_LOG"
case " $* " in
  *" image inspect "*)
    printf 'sha256:testimage\n'
    exit 0
    ;;
esac
if [ "${DOCKER_STUB_OWNED:-}" = 1 ]; then
  case " $* " in
    *" ps -a "*) printf '%s owned-container\n' "$CW_E2E_PROJECT"; exit 0 ;;
    *" ps "*) printf '%s stub-container\n' "$CW_E2E_PROJECT"; exit 0 ;;
  esac
fi
exit 0
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/docker"
  DOCKER_STUB_LOG=$BATS_TEST_TMPDIR/docker.log
  export DOCKER_STUB_LOG
  : >"$DOCKER_STUB_LOG"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  export PATH

  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/e2e/cluster/harness.sh"
  cw_cluster_defaults

  cw_test_write_issued() {
    mkdir -p "$CW_E2E_RUN_DIR/issued"
    jq -n '{id: "1", recorded_at: 100, fullchain_sha256: "NEW",
      has_private_key: true}' >"$CW_E2E_RUN_DIR/issued/1.json"
  }
  cw_test_write_lock() {
    mkdir -p "$CW_E2E_RUN_DIR/locks"
    jq -n '{state: "clear"}' >"$CW_E2E_RUN_DIR/locks/certwarden.json"
  }
  cw_test_write_apisix() {
    mkdir -p "$CW_E2E_RUN_DIR/apisix"
    for _cw_test_state_node in 1 2 3; do
      jq -n --arg node "apisix$_cw_test_state_node" \
        '{node: $node, cert_sha256: "ABC", has_private_key: true}' \
        >"$CW_E2E_RUN_DIR/apisix/ssl-1-apisix$_cw_test_state_node.json"
    done
  }
}

@test "cluster CLI documents every staged entry point" {
  run "$CERTWARDEN_ROOT/tests/e2e/cluster/run.sh" help
  [ "$status" -eq 0 ]
  for command in up doctor drive collect down all; do
    case $output in
    *"$command"*) ;;
    *) return 1 ;;
    esac
  done
  case $output in
  *"single-host"*) ;;
  *) return 1 ;;
  esac
}

@test "cluster CLI rejects an unknown stage" {
  run "$CERTWARDEN_ROOT/tests/e2e/cluster/run.sh" bogus
  [ "$status" -eq 2 ]
}

@test "cluster run pointer is separate from the single-Node pointer" {
  [ "$CW_E2E_RUN_POINTER" = "$CW_E2E_EVIDENCE_ROOT/cluster-current" ]

  cw_run_new

  [ -f "$CW_E2E_EVIDENCE_ROOT/cluster-current" ]
  [ ! -e "$CW_E2E_EVIDENCE_ROOT/current" ]
}

@test "node cycle uses its own Certwarden service and records the exit" {
  mkdir -p "$CW_E2E_RUN_DIR/cycles" "$CW_E2E_TMP"
  : >"$DOCKER_STUB_LOG"

  run cw_cluster_cycle b cycle-b-1 -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0

  [ "$status" -eq 0 ]
  [ -f "$CW_E2E_RUN_DIR/cycles/cycle-b-1.rc" ]
  [ "$(cat "$CW_E2E_RUN_DIR/cycles/cycle-b-1.rc")" -eq 0 ]
  run cat "$DOCKER_STUB_LOG"
  case $output in
  *"compose -p certwarden-e2e-cluster-test-run"*"run --rm --no-deps -T -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 certwarden-b run-cycle"*) ;;
  *) return 1 ;;
  esac
}

@test "cluster keep cycle uses no-ACME and read-only Admin credentials" {
  mkdir -p "$CW_E2E_RUN_DIR/cycles" "$CW_E2E_TMP"
  : >"$DOCKER_STUB_LOG"

  run cw_cluster_cycle_keep b keep-b

  [ "$status" -eq 0 ]
  [ "$(cat "$CW_E2E_RUN_DIR/cycles/keep-b.rc")" -eq 0 ]
  run cat "$DOCKER_STUB_LOG"
  case $output in
  *"run --rm --no-deps -T -e CERTWARDEN_RENEW_THRESHOLD_DAYS=0 -e CERTWARDEN_ACME_ACCOUNT_EMAIL= -e CERTWARDEN_ACME_SERVER= -e CERTWARDEN_APISIX_ADMIN_KEY=e2e-viewer-key certwarden-b run-cycle"*) ;;
  *) return 1 ;;
  esac
}

@test "scenario state evidence preserves issued metadata and lock" {
  cw_record_issued() {
    mkdir -p "$CW_E2E_RUN_DIR/issued"
    jq -n '{id: "1", recorded_at: 100, fullchain_sha256: "ABC",
      has_private_key: true}' >"$CW_E2E_RUN_DIR/issued/1.json"
  }
  cw_record_lock() {
    mkdir -p "$CW_E2E_RUN_DIR/locks"
    jq -n '{state: "clear"}' >"$CW_E2E_RUN_DIR/locks/certwarden.json"
  }
  cw_cluster_record_apisix_all() {
    mkdir -p "$CW_E2E_RUN_DIR/apisix"
    for _cw_test_node in 1 2 3; do
      jq -n --arg node "apisix$_cw_test_node" \
        '{node: $node, cert_sha256: "ABC", has_private_key: true}' \
        >"$CW_E2E_RUN_DIR/apisix/ssl-1-apisix$_cw_test_node.json"
    done
  }

  run cw_cluster_scenario_record_state contention

  [ "$status" -eq 0 ]
  for _cw_test_file in issued.json lock.json apisix1.json apisix2.json apisix3.json; do
    [ -f "$CW_E2E_RUN_DIR/scenarios/contention/$_cw_test_file" ]
  done
  run jq -e '.recorded_at == 100 and .fullchain_sha256 == "ABC"' \
    "$CW_E2E_RUN_DIR/scenarios/contention/issued.json"
  [ "$status" -eq 0 ]
  run jq -er '.state' "$CW_E2E_RUN_DIR/scenarios/contention/lock.json"
  [ "$output" = clear ]
}

@test "three-APISIX convergence requires one shared fingerprint" {
  cw_cluster_wait_cert() {
    _cw_port=$1
    _cw_out=$3
    printf '%s\n' "${FAKE_FP:-same}" | sed "s/PORT/$_cw_port/" >"$_cw_out"
  }
  cw_fingerprint() { cat "$1"; }
  cw_assert_domains() { return 0; }
  cw_assert_p384() { return 0; }
  cw_assert_short_lived() { return 0; }
  cw_record_cert() { return 0; }

  FAKE_FP=same
  export FAKE_FP
  run cw_cluster_assert_converged test alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test
  [ "$status" -eq 0 ]

  FAKE_FP=fingerprint-PORT
  export FAKE_FP
  run cw_cluster_assert_converged test alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test
  [ "$status" -ne 0 ]
}

@test "cluster doctor is read-only and records the result" {
  CW_E2E_OWNED=1
  CW_E2E_STARTED=1
  export CW_E2E_OWNED CW_E2E_STARTED
  export DOCKER_STUB_OWNED=1
  cw_state_write
  mkdir -p "$CW_E2E_RUN_DIR/up"
  jq -n '{id: "sha256:testimage"}' >"$CW_E2E_RUN_DIR/up/build.json"
  cw_check_pebble() { return 0; }
  cw_check_challtestsrv() { return 0; }
  cw_cluster_doctor_admin() { return 0; }
  cw_cluster_check_quorum() { return 0; }
  cw_cluster_check_apisix_one() { return 0; }
  : >"$DOCKER_STUB_LOG"

  run cw_cmd_doctor

  [ "$status" -eq 0 ]
  [ -f "$CW_E2E_RUN_DIR/doctor/doctor.rc" ]
  [ "$(cat "$CW_E2E_RUN_DIR/doctor/doctor.rc")" -eq 0 ]
  run jq -e '.doctor.rc == 0' "$CW_E2E_RUN_DIR/manifest.json"
  [ "$status" -eq 0 ]
  run cat "$DOCKER_STUB_LOG"
  case $output in
  *"image inspect"*) ;;
  *) return 1 ;;
  esac
  for forbidden in ' up' ' down' ' stop' ' start' ' restart' ' rm' \
    ' build' ' kill' ' pause' ' unpause'; do
    case $output in
    *"$forbidden"*) return 1 ;;
    esac
  done
}

@test "cluster doctor build check rejects an image different from up metadata" {
  mkdir -p "$CW_E2E_RUN_DIR/up"
  jq -n '{id: "sha256:testimage"}' >"$CW_E2E_RUN_DIR/up/build.json"

  run cw_doctor_build
  [ "$status" -eq 0 ]
  case $output in
  *"matches up/build.json"*) ;;
  *) return 1 ;;
  esac

  jq -n '{id: "sha256:stale"}' >"$CW_E2E_RUN_DIR/up/build.json"
  run cw_doctor_build
  [ "$status" -ne 0 ]
  case $output in
  *"does not match expected"*) ;;
  *) return 1 ;;
  esac
}

@test "cluster manifest records topology, simulation, and all nodes" {
  cw_manifest_write 0 all

  run jq -e '
    .topology == "single-host-3-node-simulation"
    and .simulation == true
    and (.cluster.certwarden_services | length) == 3
    and (.cluster.etcd_client_ports | length) == 3
    and (.cluster.apisix_admin_ports | length) == 3
    and (.cluster.apisix_ssl_ports | length) == 3
    and .cluster.shared.lock_key == "/locks/certwarden"
    and .cluster.shared.ssl_id == "1"
  ' "$CW_E2E_RUN_DIR/manifest.json"
  [ "$status" -eq 0 ]
}

@test "cluster scenario modules expose contention, keep, and renewal" {
  [ -f "$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios/common.sh" ]
  [ -f "$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios/contention.sh" ]
  [ -f "$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios/renewal.sh" ]
  for function in \
    cw_cluster_cycle_concurrent \
    cw_cluster_scenario_roles_write \
    cw_scenario_contention \
    cw_scenario_keep \
    cw_scenario_cluster_renewal
  do
    run command -v "$function"
    [ "$status" -eq 0 ]
  done
}

@test "concurrent Cycles start every Node and wait for every result" {
  cw_cluster_cycle() {
    _cw_test_node=$1
    _cw_test_name=$2
    printf '%s\n' "$_cw_test_node" >>"$BATS_TEST_TMPDIR/started.nodes"
    printf '%s\n' "$_cw_test_name" >"$CW_E2E_TMP/$_cw_test_name.name"
    mkdir -p "$CW_E2E_RUN_DIR/cycles"
    _cw_test_rc=0
    [ "$_cw_test_node" = b ] && _cw_test_rc=7
    printf '%s\n' "$_cw_test_rc" >"$CW_E2E_RUN_DIR/cycles/$_cw_test_name.rc"
    return "$_cw_test_rc"
  }
  : >"$BATS_TEST_TMPDIR/started.nodes"

  run cw_cluster_cycle_concurrent contention cw_cluster_cycle a b c

  [ "$status" -ne 0 ]
  run sort "$BATS_TEST_TMPDIR/started.nodes"
  [ "$output" = "a
b
c" ]
  for node in a b c; do
    [ -f "$CW_E2E_TMP/contention-$node.name" ]
  done
  [ "$(cat "$CW_E2E_RUN_DIR/cycles/contention-b.rc")" -eq 7 ]
}

@test "contention roles choose a different keep Node and a third renew Node" {
  for roles in 'a b c' 'b c a' 'c a b'; do
    # shellcheck disable=SC2086
    set -- $roles
    cw_cluster_scenario_roles_write "$1"
    # shellcheck disable=SC1090
    . "$CW_E2E_RUN_DIR/scenarios/contention/roles.env"
    [ "$CW_E2E_CONTENTION_LEADER" = "$1" ]
    [ "$CW_E2E_KEEP_NODE" = "$2" ]
    [ "$CW_E2E_RENEW_NODE" = "$3" ]
  done
}

@test "cluster all drives contention, keep, contexts, renewal, propagation, one-member etcd" {
  cw_drive_one() {
    printf '%s\n' "$1" >>"$BATS_TEST_TMPDIR/features.log"
  }
  : >"$BATS_TEST_TMPDIR/features.log"

  run cw_cluster_feature_all

  [ "$status" -eq 0 ]
  printf '%s\n' contention keep contexts renewal propagation \
    etcd-one-member-down >"$BATS_TEST_TMPDIR/features.expected"
  diff -u "$BATS_TEST_TMPDIR/features.expected" \
    "$BATS_TEST_TMPDIR/features.log"
}

@test "cluster drive registers domain expansion" {
  cw_run_open() { return 0; }
  cw_cmd_collect() { return 0; }
  cw_manifest_write() { return 0; }
  cw_drive_one() {
    printf '%s %s\n' "$1" "$2" >>"$BATS_TEST_TMPDIR/dispatch.log"
  }
  CW_E2E_STARTED=1
  export CW_E2E_STARTED
  : >"$BATS_TEST_TMPDIR/dispatch.log"

  run cw_cluster_cmd_drive domain-expansion

  [ "$status" -eq 0 ]
  grep -q '^domain-expansion cw_scenario_cluster_domain_expansion$' \
    "$BATS_TEST_TMPDIR/dispatch.log"
}

@test "cluster drive registers multi-domain-ha" {
  cw_run_open() { return 0; }
  cw_cmd_collect() { return 0; }
  cw_manifest_write() { return 0; }
  cw_drive_one() {
    printf '%s %s\n' "$1" "$2" >>"$BATS_TEST_TMPDIR/dispatch.log"
  }
  CW_E2E_STARTED=1
  export CW_E2E_STARTED
  : >"$BATS_TEST_TMPDIR/dispatch.log"

  run cw_cluster_cmd_drive multi-domain-ha

  [ "$status" -eq 0 ]
  grep -q '^multi-domain-ha cw_scenario_cluster_multi_domain_ha$' \
    "$BATS_TEST_TMPDIR/dispatch.log"
}

@test "cluster drive registers contention, keep, and renewal scenarios" {
  cw_run_open() { return 0; }
  cw_cmd_collect() { return 0; }
  cw_manifest_write() { return 0; }
  cw_drive_one() {
    printf '%s %s\n' "$1" "$2" >>"$BATS_TEST_TMPDIR/dispatch.log"
  }
  CW_E2E_STARTED=1
  export CW_E2E_STARTED
  : >"$BATS_TEST_TMPDIR/dispatch.log"

  run cw_cmd_drive contention
  [ "$status" -eq 0 ]
  run cw_cmd_drive keep
  [ "$status" -eq 0 ]
  run cw_cmd_drive renewal
  [ "$status" -eq 0 ]

  grep -q '^contention cw_feature_cluster_contention$' \
    "$BATS_TEST_TMPDIR/dispatch.log"
  grep -q '^keep cw_feature_cluster_keep$' \
    "$BATS_TEST_TMPDIR/dispatch.log"
  grep -q '^renewal cw_feature_cluster_renewal$' \
    "$BATS_TEST_TMPDIR/dispatch.log"
}

@test "fingerprint convergence waits for all APISIXes to change together" {
  sleep() { :; }
  cw_cluster_serving_fingerprint() {
    _cw_test_fp_port=$1
    _cw_test_fp_count_file=$BATS_TEST_TMPDIR/fp-count-$_cw_test_fp_port
    _cw_test_fp_count=0
    if [ -f "$_cw_test_fp_count_file" ]; then
      _cw_test_fp_count=$(cat "$_cw_test_fp_count_file")
    fi
    _cw_test_fp_count=$((_cw_test_fp_count + 1))
    printf '%s\n' "$_cw_test_fp_count" >"$_cw_test_fp_count_file"
    if [ "$_cw_test_fp_count" -lt 2 ]; then
      printf 'OLD\n'
    else
      printf 'NEW\n'
    fi
  }
  CW_E2E_CONVERGE_LIMIT=3
  export CW_E2E_CONVERGE_LIMIT

  run cw_cluster_wait_fingerprint_change OLD alpha.certwarden.test
  [ "$status" -eq 0 ]

  cw_cluster_serving_fingerprint() {
    case $1 in
    *3) printf 'NEW-A\n' ;;
    *) printf 'NEW-B\n' ;;
    esac
  }
  CW_E2E_CONVERGE_LIMIT=1
  export CW_E2E_CONVERGE_LIMIT
  run cw_cluster_wait_fingerprint_change OLD alpha.certwarden.test
  [ "$status" -ne 0 ]
}

@test "contention records one leader and assigns distinct follow-up roles" {
  cw_cluster_assert_empty() { return 0; }
  cw_cluster_cycle_concurrent() {
    for _cw_test_node in a b c; do
      mkdir -p "$CW_E2E_RUN_DIR/cycles"
      printf '0\n' \
        >"$CW_E2E_RUN_DIR/cycles/contention-$_cw_test_node.rc"
      case $_cw_test_node in
      a)
        printf '점유\n' \
          >"$CW_E2E_RUN_DIR/cycles/contention-$_cw_test_node.log"
        ;;
      b)
        printf '[test] Cert success.\n' \
          >"$CW_E2E_RUN_DIR/cycles/contention-$_cw_test_node.log"
        ;;
      c)
        printf 'Container created\n' \
          >"$CW_E2E_RUN_DIR/cycles/contention-$_cw_test_node.log"
        ;;
      esac
    done
    return 0
  }
  cw_assert_no_cloudflare() { return 0; }
  cw_cluster_assert_converged() { return 0; }
  cw_cluster_assert_issued_namespace() { return 0; }
  cw_assert_issued_copy() { return 0; }
  cw_record_issued() { cw_test_write_issued; }
  cw_cluster_assert_single_ssl() { return 0; }
  cw_assert_lock_clear() { return 0; }
  cw_record_lock() { cw_test_write_lock; }
  cw_cluster_serving_fingerprint() {
    printf 'NEW\n' >"$3"
    printf 'NEW\n'
  }
  cw_cluster_record_etcd() { return 0; }
  cw_cluster_record_apisix_all() { cw_test_write_apisix; }

  run cw_scenario_contention

  [ "$status" -eq 0 ]
  run jq -er '.leader' \
    "$CW_E2E_RUN_DIR/scenarios/contention/result.json"
  [ "$output" = b ]
  run jq -er '.nodes[] | select(.node == "b") | .role' \
    "$CW_E2E_RUN_DIR/scenarios/contention/result.json"
  [ "$output" = leader ]
  # shellcheck disable=SC1090
  . "$CW_E2E_RUN_DIR/scenarios/contention/roles.env"
  [ "$CW_E2E_CONTENTION_LEADER" = b ]
  [ "$CW_E2E_KEEP_NODE" = c ]
  [ "$CW_E2E_RENEW_NODE" = a ]
}

@test "keep Cycle leaves the Certificate, issued copy, and SSL resource unchanged" {
  cw_cluster_scenario_roles_write b
  cw_cluster_scenario_roles_load
  cw_cluster_scenario_snapshot() { return 0; }
  cw_cluster_scenario_fingerprint_of() { printf 'SAME\n'; }
  cw_cluster_scenario_assert_snapshot_converged() { return 0; }
  cw_cluster_issued_recorded_at() { printf '100\n'; }
  cw_cluster_ssl_update_time() { printf '200\n'; }
  cw_cluster_cycle_keep() {
    _cw_test_name=$2
    mkdir -p "$CW_E2E_RUN_DIR/cycles"
    printf '0\n' >"$CW_E2E_RUN_DIR/cycles/$_cw_test_name.rc"
    printf 'Container created\n' \
      >"$CW_E2E_RUN_DIR/cycles/$_cw_test_name.log"
    return 0
  }
  cw_assert_no_cloudflare() { return 0; }
  cw_assert_lock_clear() { return 0; }
  cw_record_issued() { cw_test_write_issued; }
  cw_record_lock() { cw_test_write_lock; }
  cw_cluster_record_etcd() { return 0; }
  cw_cluster_record_apisix_all() { cw_test_write_apisix; }

  run cw_scenario_keep

  [ "$status" -eq 0 ]
  run jq -er '.node' "$CW_E2E_RUN_DIR/scenarios/keep/result.json"
  [ "$output" = c ]
  run jq -e '
    .before_sha256 == "SAME"
    and .after_sha256 == "SAME"
    and .issued_recorded_at_before == 100
    and .issued_recorded_at_after == 100
    and .ssl_update_time_before == 200
    and .ssl_update_time_after == 200
    and .acme == false
    and .ssl_write == false
  ' "$CW_E2E_RUN_DIR/scenarios/keep/result.json"
  [ "$status" -eq 0 ]
}

@test "cluster renewal changes all serving fingerprints and the issued copy" {
  cw_cluster_scenario_roles_write b
  cw_cluster_scenario_roles_load
  FAKE_FP=OLD
  FAKE_RECORDED_AFTER=0
  export FAKE_FP FAKE_RECORDED_AFTER
  cw_cluster_scenario_snapshot() {
    _cw_test_snap_dir=$CW_E2E_RUN_DIR/scenarios/$1
    mkdir -p "$_cw_test_snap_dir"
    jq -n --arg fp "$FAKE_FP" \
      '{sni: "alpha.certwarden.test", fingerprints: [
        {node: "1", present: true, sha256: $fp},
        {node: "2", present: true, sha256: $fp},
        {node: "3", present: true, sha256: $fp}
      ]}' >"$_cw_test_snap_dir/fingerprints.json"
  }
  cw_cluster_issued_recorded_at() {
    if [ "$FAKE_RECORDED_AFTER" = 1 ]; then
      printf '101\n'
    else
      printf '100\n'
    fi
  }
  cw_cluster_cycle() {
    _cw_test_name=$2
    mkdir -p "$CW_E2E_RUN_DIR/cycles"
    printf '0\n' >"$CW_E2E_RUN_DIR/cycles/$_cw_test_name.rc"
    printf '[test] Cert success.\nAdding TXT value: token\n' \
      >"$CW_E2E_RUN_DIR/cycles/$_cw_test_name.log"
    FAKE_FP=NEW
    FAKE_RECORDED_AFTER=1
    export FAKE_FP FAKE_RECORDED_AFTER
    return 0
  }
  cw_assert_no_cloudflare() { return 0; }
  cw_cluster_wait_fingerprint_change() { return 0; }
  cw_cluster_assert_converged() { return 0; }
  cw_cluster_assert_issued_namespace() { return 0; }
  cw_assert_issued_copy() { return 0; }
  cw_record_issued() {
    mkdir -p "$CW_E2E_RUN_DIR/issued"
    jq -n --arg fp "$FAKE_FP" \
      '{fullchain_sha256: $fp, recorded_at: 101}' \
      >"$CW_E2E_RUN_DIR/issued/1.json"
  }
  cw_cluster_assert_single_ssl() { return 0; }
  cw_assert_lock_clear() { return 0; }
  cw_record_lock() { cw_test_write_lock; }
  cw_cluster_record_etcd() { return 0; }
  cw_cluster_record_apisix_all() { cw_test_write_apisix; }

  run cw_scenario_cluster_renewal

  [ "$status" -eq 0 ]
  run jq -e '
    .node == "a"
    and .before_sha256 == "OLD"
    and .after_sha256 == "NEW"
    and .issued_fullchain_sha256 == "NEW"
    and .issued_recorded_at_before == 100
    and .issued_recorded_at_after == 101
    and .dns01 == true
    and .acme == true
  ' "$CW_E2E_RUN_DIR/scenarios/renewal/result.json"
  [ "$status" -eq 0 ]
}

@test "cluster scenarios do not use fixed sleeps" {
  for scenario in "$CERTWARDEN_ROOT"/tests/e2e/cluster/scenarios/*.sh; do
    [ -f "$scenario" ] || continue
    run grep -nE 'sleep [2-9][0-9]*' "$scenario"
    [ "$status" -ne 0 ]
  done
}

@test "contention elects one leader and records keep and renew Nodes" {
  cw_cluster_assert_empty() { return 0; }
  cw_assert_no_cloudflare() { return 0; }
  cw_cluster_assert_converged() { return 0; }
  cw_cluster_assert_issued_namespace() { return 0; }
  cw_assert_issued_copy() { return 0; }
  cw_record_issued() { cw_test_write_issued; }
  cw_cluster_assert_single_ssl() { return 0; }
  cw_assert_lock_clear() { return 0; }
  cw_record_lock() { cw_test_write_lock; }
  cw_cluster_record_etcd() { return 0; }
  cw_cluster_record_apisix_all() { cw_test_write_apisix; }
  cw_cluster_scenario_snapshot() { return 0; }
  cw_cluster_scenario_assert_snapshot_converged() { return 0; }
  cw_cluster_cycle_concurrent() {
    for _cw_test_node in a b c; do
      mkdir -p "$CW_E2E_RUN_DIR/cycles"
      printf '0\n' \
        >"$CW_E2E_RUN_DIR/cycles/contention-$_cw_test_node.rc"
      case $_cw_test_node in
      a) printf '점유\n' \
        >"$CW_E2E_RUN_DIR/cycles/contention-$_cw_test_node.log" ;;
      b) printf '[test] Cert success.\n' \
        >"$CW_E2E_RUN_DIR/cycles/contention-$_cw_test_node.log" ;;
      c) printf 'Container created\n' \
        >"$CW_E2E_RUN_DIR/cycles/contention-$_cw_test_node.log" ;;
      esac
    done
    return 0
  }

  run cw_scenario_contention

  [ "$status" -eq 0 ]
  run jq -er '.leader' \
    "$CW_E2E_RUN_DIR/scenarios/contention/result.json"
  [ "$output" = b ]
  run jq -er '.nodes[] | select(.node == "a") | .role' \
    "$CW_E2E_RUN_DIR/scenarios/contention/result.json"
  [ "$output" = occupied ]
  run jq -er '.nodes[] | select(.node == "c") | .role' \
    "$CW_E2E_RUN_DIR/scenarios/contention/result.json"
  [ "$output" = keep ]
  # shellcheck disable=SC1090
  . "$CW_E2E_RUN_DIR/scenarios/contention/roles.env"
  [ "$CW_E2E_CONTENTION_LEADER" = b ]
  [ "$CW_E2E_KEEP_NODE" = c ]
  [ "$CW_E2E_RENEW_NODE" = a ]
}

@test "cluster renewal uses DNS-01 and replaces every serving fingerprint" {
  cw_cluster_cycle() {
    _cw_test_node=$1
    _cw_test_name=$2
    mkdir -p "$CW_E2E_RUN_DIR/cycles"
    printf '0\n' >"$CW_E2E_RUN_DIR/cycles/$_cw_test_name.rc"
    printf '[test] Adding TXT value: token\n[test] Cert success.\n' \
      >"$CW_E2E_RUN_DIR/cycles/$_cw_test_name.log"
  }
  cw_cluster_scenario_snapshot() {
    _cw_test_snap_dir=$CW_E2E_RUN_DIR/scenarios/$1
    mkdir -p "$_cw_test_snap_dir"
    case $1 in
    */before) _cw_test_snap_fp=OLD ;;
    *) _cw_test_snap_fp=NEW ;;
    esac
    jq -n --arg fp "$_cw_test_snap_fp" '
      {sni: "alpha.certwarden.test",
       fingerprints: [
         {node: "1", present: true, sha256: $fp},
         {node: "2", present: true, sha256: $fp},
         {node: "3", present: true, sha256: $fp}
       ]}' >"$_cw_test_snap_dir/fingerprints.json"
  }
  cw_cluster_wait_fingerprint_change() { return 0; }
  cw_cluster_assert_converged() { return 0; }
  cw_cluster_assert_issued_namespace() { return 0; }
  cw_assert_issued_copy() { return 0; }
  cw_cluster_assert_single_ssl() { return 0; }
  cw_assert_lock_clear() { return 0; }
  cw_record_lock() { cw_test_write_lock; }
  cw_cluster_record_etcd() { return 0; }
  cw_cluster_record_apisix_all() { cw_test_write_apisix; }
  cw_assert_no_cloudflare() { return 0; }
  cw_cluster_issued_recorded_at() { printf '100\n'; }
  cw_record_issued() {
    mkdir -p "$CW_E2E_RUN_DIR/issued"
    printf '{"fullchain_sha256":"NEW"}\n' \
      >"$CW_E2E_RUN_DIR/issued/1.json"
  }

  run cw_scenario_cluster_renewal c

  [ "$status" -eq 0 ]
  run jq -er '.after_sha256' \
    "$CW_E2E_RUN_DIR/scenarios/renewal/result.json"
  [ "$output" = NEW ]
  run jq -er '.dns01' \
    "$CW_E2E_RUN_DIR/scenarios/renewal/result.json"
  [ "$output" = true ]
}

@test "standalone scenario command fails when private-key evidence is found" {
  cw_run_open() { return 0; }
  CW_E2E_STARTED=1
  export CW_E2E_STARTED
  CW_E2E_CLUSTER_DIR=$BATS_TEST_TMPDIR/cluster
  export CW_E2E_CLUSTER_DIR
  mkdir -p "$CW_E2E_CLUSTER_DIR/scenarios" \
    "$CW_E2E_RUN_DIR/scenarios/security-probe"
  printf '#!/bin/sh\nexit 0\n' \
    >"$CW_E2E_CLUSTER_DIR/scenarios/security-probe.sh"
  chmod +x "$CW_E2E_CLUSTER_DIR/scenarios/security-probe.sh"

  run cw_cmd_scenario security-probe
  [ "$status" -eq 0 ]

  printf '%s\n' '-----BEGIN PRIVATE KEY-----' \
    >"$CW_E2E_RUN_DIR/scenarios/security-probe/leak.txt"
  run cw_cmd_scenario security-probe
  [ "$status" -ne 0 ]
  [ ! -e "$CW_E2E_RUN_DIR/scenarios/security-probe/leak.txt" ]
  grep -q 'private key scan: removed' \
    "$CW_E2E_RUN_DIR/security/private-key-scan.txt"
  run jq -e '
    .command == "scenario" and .result == "failure"
    and .exit_code != 0
    and .security.private_key_scan_rc == 1
  ' "$CW_E2E_RUN_DIR/manifest.json"
  [ "$status" -eq 0 ]
}

@test "scenario begin invalidates stale result and feature evidence" {
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios/lib.sh"
  mkdir -p "$CW_E2E_RUN_DIR/scenarios/stale-test" \
    "$CW_E2E_RUN_DIR/features"
  printf '{"result":"success"}\n' \
    >"$CW_E2E_RUN_DIR/scenarios/stale-test/result.json"
  printf '{"name":"stale-test","result":"success"}\n' \
    >"$CW_E2E_RUN_DIR/features/stale-test.json"

  cw_scenario_begin stale-test pr 120 false

  [ ! -e "$CW_E2E_RUN_DIR/scenarios/stale-test/result.json" ]
  [ ! -e "$CW_E2E_RUN_DIR/features/stale-test.json" ]
  [ -f "$CW_E2E_RUN_DIR/scenarios/stale-test/scenario.json" ]
}

@test "cluster etcd reads through a live member when etcd1 is stopped" {
  cw_etcdctl_member() {
    printf '%s\n' "$1" >>"$BATS_TEST_TMPDIR/etcd-members.log"
    [ "$1" != etcd1 ] || return 1
    [ "$1" = etcd2 ] && printf '{"ok":true}'
  }
  : >"$BATS_TEST_TMPDIR/etcd-members.log"

  run cw_cluster_etcdctl get /test --print-value-only

  [ "$status" -eq 0 ]
  [ "$output" = '{"ok":true}' ]
  printf 'etcd1\netcd2\n' >"$BATS_TEST_TMPDIR/etcd-members.expected"
  diff -u "$BATS_TEST_TMPDIR/etcd-members.expected" \
    "$BATS_TEST_TMPDIR/etcd-members.log"

  cw_etcdctl_member() { return 1; }
  run cw_cluster_etcdctl get /test
  [ "$status" -ne 0 ]
}

@test "cluster domain cleanup refuses delete when issued read fails" {
  cw_cluster_admin_request_for() {
    printf '{"list":[{"value":{"id":"1"}}]}\n'
  }
  cw_etcdctl() { return 1; }
  cw_cluster_admin_delete_for() {
    : >"$BATS_TEST_TMPDIR/cluster-delete-called"
    printf '200\n'
  }

  run cw_scenario_cluster_domain_state_cleanup

  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/cluster-delete-called" ]
}

@test "domain cleanup rejects an unparseable SSL list before deleting" {
  cw_admin_request() { printf 'not-json\n'; }
  cw_admin_delete_status() {
    : >"$BATS_TEST_TMPDIR/single-delete-called"
    printf '200\n'
  }
  run cw_domain_state_cleanup
  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/single-delete-called" ]

  cw_cluster_admin_request_for() { printf '{"unexpected":true}\n'; }
  cw_cluster_admin_delete_for() {
    : >"$BATS_TEST_TMPDIR/cluster-delete-called"
    printf '200\n'
  }
  run cw_scenario_cluster_domain_state_cleanup
  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/cluster-delete-called" ]
}

@test "cluster domain cleanup fails on an Admin delete error status" {
  cw_cluster_admin_request_for() {
    printf '{"list":[{"value":{"id":"1"}}]}\n'
  }
  cw_etcdctl() { return 0; }
  cw_cluster_admin_delete_for() { printf '500\n'; }

  run cw_scenario_cluster_domain_state_cleanup

  [ "$status" -ne 0 ]
  case $output in
  *'HTTP 500'*) ;;
  *) return 1 ;;
  esac
}

@test "nightly refusal does not write metadata into an existing active run" {
  CW_E2E_RUN_DIR=$BATS_TEST_TMPDIR/active-run
  CW_E2E_RUN_ID=active-run
  CW_E2E_PROJECT=certwarden-e2e-active-run
  CW_E2E_RUN_GENERATION=active-generation
  CW_E2E_OWNED=1
  CW_E2E_STARTED=1
  export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT
  export CW_E2E_RUN_GENERATION CW_E2E_OWNED CW_E2E_STARTED
  mkdir -p "$CW_E2E_RUN_DIR/state"
  cw_state_write
  cw_state_index_write
  active_index=$(cat "$CW_E2E_STATE_DIR/current")

  run cw_cmd_nightly

  [ "$status" -ne 0 ]
  [ ! -e "$CW_E2E_RUN_DIR/nightly-run.json" ]
  [ "$(cat "$CW_E2E_STATE_DIR/current")" = "$active_index" ]
  grep -q "CW_E2E_STARTED='1'" "$CW_E2E_RUN_DIR/state/env"
}

@test "restart matrix refusal preserves an existing active run" {
  CW_E2E_RUN_DIR=$BATS_TEST_TMPDIR/active-run
  CW_E2E_RUN_ID=active-run
  CW_E2E_PROJECT=certwarden-e2e-active-run
  CW_E2E_RUN_GENERATION=active-generation
  CW_E2E_OWNED=1
  CW_E2E_STARTED=1
  export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT
  export CW_E2E_RUN_GENERATION CW_E2E_OWNED CW_E2E_STARTED
  mkdir -p "$CW_E2E_RUN_DIR/state"
  cw_state_write
  cw_state_index_write

  run cw_cmd_restart_matrix

  [ "$status" -ne 0 ]
  [ ! -e "$CW_E2E_RUN_DIR/restart-matrix-run.json" ]
  grep -q "CW_E2E_STARTED='1'" "$CW_E2E_RUN_DIR/state/env"
}
