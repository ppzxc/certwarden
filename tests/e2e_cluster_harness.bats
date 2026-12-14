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

  cat > "$BATS_TEST_TMPDIR/bin/docker" << 'EOF'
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
  : > "$DOCKER_STUB_LOG"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  export PATH

  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/e2e/cluster/harness.sh"
  cw_cluster_defaults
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
  : > "$DOCKER_STUB_LOG"

  run cw_cluster_cycle b cycle-b-1 -e RENEW_THRESHOLD_DAYS=0

  [ "$status" -eq 0 ]
  [ -f "$CW_E2E_RUN_DIR/cycles/cycle-b-1.rc" ]
  [ "$(cat "$CW_E2E_RUN_DIR/cycles/cycle-b-1.rc")" -eq 0 ]
  run cat "$DOCKER_STUB_LOG"
  case $output in
    *"compose -p certwarden-e2e-cluster-test-run"*"run --rm --no-deps -T -e RENEW_THRESHOLD_DAYS=0 certwarden-b run-cycle"*) ;;
    *) return 1 ;;
  esac
}

@test "three-APISIX convergence requires one shared fingerprint" {
  cw_cluster_wait_cert() {
    _cw_port=$1
    _cw_out=$3
    printf '%s\n' "${FAKE_FP:-same}" | sed "s/PORT/$_cw_port/" > "$_cw_out"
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
  cw_check_pebble() { return 0; }
  cw_check_challtestsrv() { return 0; }
  cw_cluster_doctor_admin() { return 0; }
  cw_cluster_check_quorum() { return 0; }
  cw_cluster_check_apisix_one() { return 0; }
  : > "$DOCKER_STUB_LOG"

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