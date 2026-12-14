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
  mkdir -p "$CW_E2E_RUN_DIR/cycles" "$CW_E2E_TMP" \
    "$BATS_TEST_TMPDIR/bin"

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

@test "scenario metadata assigns one-member to PR and quorum loss/rolling to nightly" {
  scenario_dir=$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios
  for scenario in etcd-one-member-down etcd-quorum-loss \
    etcd-rolling-restart; do
    [ -f "$scenario_dir/$scenario.meta" ]
    grep -q "^name=$scenario$" "$scenario_dir/$scenario.meta"
    grep -q '^manual=true$' "$scenario_dir/$scenario.meta"
    grep -q "^drive=$scenario$" "$scenario_dir/$scenario.meta"
    grep -q '^topology=single-host-3-node-simulation$' \
      "$scenario_dir/$scenario.meta"
  done
  grep -q '^tier=pr$' "$scenario_dir/etcd-one-member-down.meta"
  grep -q '^tier=nightly$' "$scenario_dir/etcd-quorum-loss.meta"
  grep -q '^tier=nightly$' "$scenario_dir/etcd-rolling-restart.meta"
}

@test "PR all runs the one-member check but not quorum loss or rolling" {
  : > "$BATS_TEST_TMPDIR/drive-calls"
  cw_drive_one() { printf '%s\n' "$1" >> "$BATS_TEST_TMPDIR/drive-calls"; }
  cw_feature_cluster_issuance() { return 0; }
  cw_feature_cluster_contexts() { return 0; }
  cw_feature_cluster_propagation() { return 0; }
  cw_scenario_etcd_one_member_down() { return 0; }

  run cw_feature_all

  [ "$status" -eq 0 ]
  grep -qx 'etcd-one-member-down' "$BATS_TEST_TMPDIR/drive-calls"
  ! grep -q 'etcd-quorum-loss' "$BATS_TEST_TMPDIR/drive-calls"
  ! grep -q 'etcd-rolling-restart' "$BATS_TEST_TMPDIR/drive-calls"
}

@test "quorum assertion counts healthy members and requires one leader" {
  cw_cluster_etcdctl_any() {
    printf '%s' '{"members":[{"name":"etcd1"},{"name":"etcd2"},{"name":"etcd3"}]}'
  }
  cw_cluster_etcd_health_port() {
    [ "$1" != "$CW_E2E_ETCD3_PORT" ]
  }
  cw_scenario_etcdctl_member() {
    printf '%s' '[{"Status":{"leader":7}}]'
  }

  run cw_cluster_assert_quorum 2
  [ "$status" -eq 0 ]

  run cw_cluster_assert_quorum 3
  [ "$status" -ne 0 ]

  cw_scenario_etcdctl_member() {
    case $1 in
      etcd1) printf '%s' '[{"Status":{"leader":7}}]' ;;
      *) printf '%s' '[{"Status":{"leader":8}}]' ;;
    esac
  }
  run cw_cluster_assert_quorum 2
  [ "$status" -ne 0 ]
}

@test "no-quorum check requires no leader and a failed member list" {
  cw_cluster_etcd_health_port() {
    [ "$1" = "$CW_E2E_ETCD1_PORT" ]
  }
  cw_scenario_etcdctl_member() {
    printf '%s' '[{"Status":{"leader":0}}]'
  }
  cw_cluster_etcdctl_any() { return 1; }

  run cw_cluster_check_no_quorum
  [ "$status" -eq 0 ]

  cw_cluster_etcdctl_any() {
    printf '%s' '{"members":[]}'
  }
  run cw_cluster_check_no_quorum
  [ "$status" -ne 0 ]

  cw_cluster_etcdctl_any() { return 1; }
  cw_scenario_etcdctl_member() {
    printf '%s' '[{"Status":{"leader":7}}]'
  }
  run cw_cluster_check_no_quorum
  [ "$status" -ne 0 ]
}

@test "quorum-loss Cycle log rejects ACME and renew markers" {
  log=$BATS_TEST_TMPDIR/cycle.log
  printf 'e2e: lock acquisition failed\n' > "$log"
  run cw_scenario_assert_no_acme_write "$log"
  [ "$status" -eq 0 ]

  printf 'Cert success\n' > "$log"
  run cw_scenario_assert_no_acme_write "$log"
  [ "$status" -ne 0 ]

  printf 'dns_challtestsrv\n' > "$log"
  run cw_scenario_assert_no_acme_write "$log"
  [ "$status" -ne 0 ]
}

@test "quorum-loss rejects early ACME setup and write markers" {
  log=$BATS_TEST_TMPDIR/cycle.log
  for marker in \
    'Using CA: https://pebble:14000/dir' \
    'Multi domain=' \
    'Adding TXT value: token for domain: _acme-challenge.alpha.certwarden.test' \
    'Verification finished, beginning signing.' \
    "Order status is 'processing'" \
    'Downloading cert.' \
    'Installing key to: /tmp/key.pem' \
    'Installing full chain to: /tmp/fullchain.pem'
  do
    printf '%s\n' "$marker" > "$log"
    run cw_scenario_assert_no_acme_write "$log"
    [ "$status" -ne 0 ] || return 1
  done
}

@test "write-required Cycle log must show ACME success" {
  log=$BATS_TEST_TMPDIR/cycle.log
  printf 'Cert success\n' > "$log"
  run cw_scenario_assert_write_required "$log"
  [ "$status" -eq 0 ]

  printf 'lock acquisition failed\n' > "$log"
  run cw_scenario_assert_write_required "$log"
  [ "$status" -ne 0 ]
}

@test "new serving fingerprint waits for all APISIXes to change" {
  cw_cluster_fetch_cert() {
    printf 'new-fingerprint\n' > "$3"
  }
  cw_fingerprint() { cat "$1"; }

  run cw_cluster_wait_new_fingerprint alpha.certwarden.test old-fingerprint

  [ "$status" -eq 0 ]
  [ "$output" = new-fingerprint ]
}

@test "scenario events are timestamped JSONL" {
  cw_scenario_event etcd-quorum-loss stop "etcd2 etcd3"

  run jq -e '
    .scenario == "etcd-quorum-loss"
    and .action == "stop"
    and .detail == "etcd2 etcd3"
    and (.ts | length) > 0
  ' "$CW_E2E_RUN_DIR/scenarios/events.jsonl"
  [ "$status" -eq 0 ]
}

@test "SSL snapshots keep metadata and never the Admin private key" {
  cert=$(cat "$CERTWARDEN_ROOT/tests/fixtures/expiry-cert.pem")
  export cert
  cw_cluster_admin_request_for() {
    jq -n --arg cert "$cert" '{value: {id: "1", cert: $cert,
      key: "PRIVATE_SENTINEL", update_time: 123,
      snis: ["alpha.certwarden.test"]}}'
  }

  cw_scenario_snapshot_ssl snapshot-test

  ! grep -R 'PRIVATE_SENTINEL' \
    "$CW_E2E_RUN_DIR/scenarios/snapshot-test"
  run jq -e '
    .id == "1"
    and .update_time == 123
    and .has_private_key == true
    and (.cert_sha256 | length) > 0
  ' "$CW_E2E_RUN_DIR/scenarios/snapshot-test/ssl-apisix1.json"
  [ "$status" -eq 0 ]
}

@test "Admin write evidence counts only mutating APISIX requests" {
  cw_compose() {
    case "$*" in
      "logs --no-color apisix1")
        printf '%s\n' \
          'apisix1-1 | 127.0.0.1 "GET /apisix/admin/ssls/1 HTTP/1.1" 200' \
          'apisix1-1 | 127.0.0.1 "PUT /apisix/admin/ssls/1 HTTP/1.1" 200' \
          'apisix1-1 | 2026/12/14 [warn] request: "PUT /apisix/admin/ssls/1 HTTP/1.1" failed'
        ;;
      "logs --no-color apisix2")
        printf '%s\n' \
          'apisix2-1 | 127.0.0.1 "DELETE /apisix/admin/ssls/1 HTTP/1.1" 200' \
          'apisix2-1 | 127.0.0.1 "PATCH /apisix/admin/ssls/1 HTTP/1.1" 200'
        ;;
      *)
        printf '%s\n' \
          'apisix3-1 | 127.0.0.1 "GET /apisix/admin/ssls/1 HTTP/1.1" 200'
        ;;
    esac
  }

  cw_scenario_record_admin_writes admin-writes-test

  run jq -e '.node == "apisix1" and .writes == 1' \
    "$CW_E2E_RUN_DIR/scenarios/admin-writes-test/admin-writes-apisix1.json"
  [ "$status" -eq 0 ]
  run jq -e '.node == "apisix2" and .writes == 2' \
    "$CW_E2E_RUN_DIR/scenarios/admin-writes-test/admin-writes-apisix2.json"
  [ "$status" -eq 0 ]
  run jq -e '.node == "apisix3" and .writes == 0' \
    "$CW_E2E_RUN_DIR/scenarios/admin-writes-test/admin-writes-apisix3.json"
  [ "$status" -eq 0 ]
  run grep -c 'PUT /apisix/admin/ssls/1' \
    "$CW_E2E_RUN_DIR/scenarios/admin-writes-test/admin-writes-apisix1.log"
  [ "$status" -eq 0 ]
  [ "$output" -eq 1 ]
}

@test "quorum-loss Admin write check rejects any APISIX mutation" {
  for label in quorum-loss-before quorum-loss-degraded; do
    mkdir -p "$CW_E2E_RUN_DIR/scenarios/$label"
    for node in apisix1 apisix2 apisix3; do
      jq -n --arg node "$node" '{node: $node, writes: 2}' \
        > "$CW_E2E_RUN_DIR/scenarios/$label/admin-writes-$node.json"
    done
  done

  run cw_scenario_assert_admin_writes_unchanged \
    quorum-loss-before quorum-loss-degraded
  [ "$status" -eq 0 ]

  jq -n '{node: "apisix2", writes: 3}' \
    > "$CW_E2E_RUN_DIR/scenarios/quorum-loss-degraded/admin-writes-apisix2.json"
  run cw_scenario_assert_admin_writes_unchanged \
    quorum-loss-before quorum-loss-degraded
  [ "$status" -ne 0 ]
}

@test "etcd scenarios use only stop/start/restart for fault injection" {
  scenario_file=$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios/etcd-quorum.sh
  run grep -En 'cw_compose (up|down|rm|build|kill|pause|unpause)' \
    "$scenario_file"
  [ "$status" -ne 0 ]
  grep -q 'cw_compose stop' "$scenario_file"
  grep -q 'cw_compose start' "$scenario_file"
  grep -q 'cw_compose restart' "$scenario_file"
}
