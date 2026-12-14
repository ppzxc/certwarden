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
  CW_E2E_TMP=$BATS_TEST_TMPDIR/tmp
  export CW_E2E_ROOT CW_E2E_DIR CW_E2E_EVIDENCE_ROOT CW_E2E_STATE_DIR
  export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT CW_E2E_TMP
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

write_state() {
  _state_path=$1
  _state_issued_fp=$2
  _state_ssl_fp=$3
  _state_key_hash=$4
  jq -n \
    --arg issued_fp "$_state_issued_fp" \
    --arg ssl_fp "$_state_ssl_fp" \
    --arg key_hash "$_state_key_hash" \
    '{
      issued: {
        present: true,
        recorded_at: 100,
        fullchain_sha256: $issued_fp,
        key_sha256: $key_hash,
        key_bytes: 10,
        fullchain_bytes: 20
      },
      ssl: {
        "1": {
          present: true,
          update_time: 99,
          cert_sha256: $ssl_fp,
          key_sha256: $key_hash
        }
      },
      lock: {state: "clear", marker: ""}
    }' > "$_state_path"
}

@test "cluster harness loads common helpers and both scenarios" {
  for function_name in \
    cw_scenario_path \
    cw_scenario_assert_unchanged \
    cw_scenario_apisix_failure \
    cw_scenario_ca_dns_failure
  do
    run command -v "$function_name"
    [ "$status" -eq 0 ] || return 1
  done
}

@test "scenario tier metadata marks both failure scenarios nightly/manual" {
  for name in apisix-failure ca-dns-failure; do
    run jq -e '
      .schema == 1
      and .issue == 19
      and .tier == "nightly"
      and .manual == true
      and .simulation == true
      and .topology == "single-host-3-node-simulation"
    ' "$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios/$name.tier.json"
    [ "$status" -eq 0 ]
  done
}

@test "same redacted state passes the no-partial-write assertion" {
  write_state "$BATS_TEST_TMPDIR/before.json" issued-a ssl-a key-a
  write_state "$BATS_TEST_TMPDIR/after.json" issued-a ssl-a key-a

  run cw_scenario_assert_unchanged \
    "$BATS_TEST_TMPDIR/before.json" "$BATS_TEST_TMPDIR/after.json"
  [ "$status" -eq 0 ]
}

@test "issued-copy, SSL resource, or lock changes fail the invariant" {
  write_state "$BATS_TEST_TMPDIR/before.json" issued-a ssl-a key-a

  write_state "$BATS_TEST_TMPDIR/issued-change.json" issued-b ssl-a key-a
  run cw_scenario_assert_unchanged \
    "$BATS_TEST_TMPDIR/before.json" "$BATS_TEST_TMPDIR/issued-change.json"
  [ "$status" -ne 0 ]

  write_state "$BATS_TEST_TMPDIR/ssl-change.json" issued-a ssl-b key-a
  run cw_scenario_assert_unchanged \
    "$BATS_TEST_TMPDIR/before.json" "$BATS_TEST_TMPDIR/ssl-change.json"
  [ "$status" -ne 0 ]

  write_state "$BATS_TEST_TMPDIR/key-change.json" issued-a ssl-a key-b
  run cw_scenario_assert_unchanged \
    "$BATS_TEST_TMPDIR/before.json" "$BATS_TEST_TMPDIR/key-change.json"
  [ "$status" -ne 0 ]

  jq '.lock = {state: "held", marker: "other"}' \
    "$BATS_TEST_TMPDIR/before.json" > "$BATS_TEST_TMPDIR/lock-change.json"
  run cw_scenario_assert_unchanged \
    "$BATS_TEST_TMPDIR/before.json" "$BATS_TEST_TMPDIR/lock-change.json"
  [ "$status" -ne 0 ]
}

@test "fingerprint waits use bounded harness waits and reject stale serving" {
  cw_wait_for() {
    _wait_name=$1
    shift
    "$@"
  }
  _serving_fp=old
  cw_scenario_serving_fingerprint() { printf '%s\n' "$_serving_fp"; }

  run cw_scenario_wait_fingerprint 2 39444 alpha.certwarden.test new
  [ "$status" -ne 0 ]

  _serving_fp=new
  run cw_scenario_wait_fingerprint 2 39444 alpha.certwarden.test new
  [ "$status" -eq 0 ]

  run cw_scenario_wait_fingerprint_change 2 39444 alpha.certwarden.test new
  [ "$status" -ne 0 ]

  _serving_fp=changed
  run cw_scenario_wait_fingerprint_change 2 39444 alpha.certwarden.test new
  [ "$status" -eq 0 ]
}

@test "a stopped APISIX must not be serving" {
  _serving_dir=$CW_E2E_RUN_DIR/scenarios/apisix-failure/serving
  mkdir -p "$_serving_dir"
  jq -n '{serving: false, sha256: "", not_after: ""}' \
    > "$_serving_dir/apisix2-stopped-2.json"

  run cw_scenario_assert_not_serving apisix-failure apisix2-stopped 2
  [ "$status" -eq 0 ]

  jq -n '{serving: true, sha256: "unexpected"}' \
    > "$_serving_dir/apisix2-stopped-2.json"
  run cw_scenario_assert_not_serving apisix-failure apisix2-stopped 2
  [ "$status" -ne 0 ]
}

@test "dependency status records CA, DNS, etcd, and every APISIX" {
  cw_scenario_probe_pebble() { return 1; }
  cw_scenario_probe_challtestsrv() { return 0; }
  cw_cluster_etcd_health_port() {
    [ "$1" != "${CW_E2E_ETCD2_PORT:-32380}" ]
  }
  cw_cluster_check_apisix_one() {
    [ "$1" != "${CW_E2E_APISIX3_ADMIN_PORT:-39182}" ]
  }

  run cw_scenario_record_dependencies apisix-failure test
  [ "$status" -eq 0 ]

  _deps=$CW_E2E_RUN_DIR/scenarios/apisix-failure/dependencies/test.json
  [ -f "$_deps" ]
  run jq -e '
    .pebble == "down"
    and .challtestsrv == "up"
    and .etcd.etcd1 == "up"
    and .etcd.etcd2 == "down"
    and .etcd.etcd3 == "up"
    and .apisix.apisix1 == "up"
    and .apisix.apisix2 == "up"
    and .apisix.apisix3 == "down"
    and .simulation == true
  ' "$_deps"
  [ "$status" -eq 0 ]
}

@test "failed dependency Cycles must identify the injected endpoint" {
  _pebble_log=$BATS_TEST_TMPDIR/pebble-failure.log
  _dns_log=$BATS_TEST_TMPDIR/challtestsrv-failure.log
  _stale_log=$BATS_TEST_TMPDIR/stale-account.log
  printf '%s\n' 'Cannot init API for: https://pebble:14000/dir' \
    > "$_pebble_log"
  printf '%s\n' \
    'curl: (7) Failed to connect to challtestsrv port 8055' \
    > "$_dns_log"
  printf '%s\n' \
    'Account https://pebble:14000/my-account/old not found.' \
    > "$_stale_log"

  run cw_scenario_assert_dependency_failure pebble "$_pebble_log"
  [ "$status" -eq 0 ]
  run cw_scenario_assert_dependency_failure challtestsrv "$_dns_log"
  [ "$status" -eq 0 ]

  run cw_scenario_assert_dependency_failure pebble "$_stale_log"
  [ "$status" -ne 0 ]
  run cw_scenario_assert_dependency_failure challtestsrv "$_stale_log"
  [ "$status" -ne 0 ]
  run cw_scenario_assert_dependency_failure pebble "$_dns_log"
  [ "$status" -ne 0 ]
  run cw_scenario_assert_dependency_failure challtestsrv "$_pebble_log"
  [ "$status" -ne 0 ]
}

@test "scenario state keeps key fingerprints but redacts private keys" {
  _public_cert=$(cat "$CERTWARDEN_ROOT/tests/e2e/pebble.minica.pem")
  _issued_key=ISSUED_PRIVATE_KEY_SENTINEL
  _admin_key=ADMIN_PRIVATE_KEY_SENTINEL
  _issued_json=$(jq -n \
    --arg key "$_issued_key" \
    --arg cert "$_public_cert" \
    '{recorded_at: 123, key: $key, fullchain: $cert}')
  _expected_key_bytes=${#_issued_key}
  _expected_key_hash=$(printf '%s' "$_issued_key" |
    sha256sum | awk '{print $1}')
  _expected_admin_hash=$(printf '%s' "$_admin_key" |
    sha256sum | awk '{print $1}')

  cw_etcdctl() {
    case ${2:-} in
      /certwarden/issued/1)
        printf '%s' "$_issued_json"
        ;;
      /locks/certwarden)
        printf ''
        ;;
      *)
        return 1
        ;;
    esac
  }
  cw_cluster_admin_request_for() {
    jq -n --arg cert "$_public_cert" --arg key "$_admin_key" \
      '{value: {update_time: 99, cert: $cert, key: $key}}'
  }
  cw_record_issued() { return 0; }
  cw_cluster_record_apisix_all() { return 0; }
  cw_record_lock() { return 0; }

  run cw_scenario_state apisix-failure redaction
  [ "$status" -eq 0 ]

  _state_file=$CW_E2E_RUN_DIR/scenarios/apisix-failure/state/redaction.json
  [ -f "$_state_file" ]
  run jq -e \
    --arg issued_hash "$_expected_key_hash" \
    --arg admin_hash "$_expected_admin_hash" \
    --argjson issued_bytes "$_expected_key_bytes" '
      .issued.present == true
      and .issued.key_sha256 == $issued_hash
      and .issued.key_bytes == $issued_bytes
      and (.ssl | length) == 3
      and .ssl["1"].key_sha256 == $admin_hash
      and .ssl["2"].key_sha256 == $admin_hash
      and .ssl["3"].key_sha256 == $admin_hash
      and .lock.state == "clear"
    ' "$_state_file"
  [ "$status" -eq 0 ]
  if grep -R -q 'PRIVATE_KEY_SENTINEL' \
    "$CW_E2E_RUN_DIR/scenarios/apisix-failure"; then
    return 1
  fi
}

@test "scenario faults are timestamped external Compose actions" {
  run cw_scenario_fault apisix-failure stop apisix2 0 \
    2026-12-14T00:00:00Z 2026-12-14T00:00:01Z
  [ "$status" -eq 0 ]

  _faults=$CW_E2E_RUN_DIR/scenarios/apisix-failure/faults.jsonl
  [ -f "$_faults" ]
  run jq -e '
    .scenario == "apisix-failure"
    and .action == "stop"
    and .service == "apisix2"
    and .rc == 0
    and .started_at == "2026-12-14T00:00:00Z"
    and .finished_at == "2026-12-14T00:00:01Z"
    and .mechanism == "docker compose"
  ' "$_faults"
  [ "$status" -eq 0 ]
}

@test "dependency policy centralizes fault and restore actions" {
  run cw_scenario_dependency_policy pebble fault
  [ "$status" -eq 0 ]
  [ "$output" = pause ]
  run cw_scenario_dependency_policy pebble restore
  [ "$status" -eq 0 ]
  [ "$output" = unpause ]
  run cw_scenario_dependency_policy challtestsrv fault
  [ "$status" -eq 0 ]
  [ "$output" = stop ]
  run cw_scenario_dependency_policy challtestsrv restore
  [ "$status" -eq 0 ]
  [ "$output" = start ]
  run cw_scenario_dependency_policy unknown fault
  [ "$status" -ne 0 ]
}

@test "scenario result is labeled simulation and records tier and cycles" {
  run cw_scenario_result apisix-failure success \
    '{"cycle":"apisix-failure-write"}' \
    "2026-01-01T00:00:00Z" 1 600
  [ "$status" -eq 0 ]

  _result=$CW_E2E_RUN_DIR/scenarios/apisix-failure/result.json
  [ -f "$_result" ]
  run jq -e '
    .scenario == "apisix-failure"
    and .issue == 19
    and .tier == "nightly"
    and .manual == true
    and .simulation == true
    and .topology == "single-host-3-node-simulation"
    and .result == "success"
    and .cycle == "apisix-failure-write"
    and .started_at == "2026-01-01T00:00:00Z"
    and (.duration_seconds | type) == "number"
    and .duration_seconds >= 0
    and .timeout_seconds == 600
  ' "$_result"
  [ "$status" -eq 0 ]
}
