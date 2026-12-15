#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  CW_E2E_ROOT=$CERTWARDEN_ROOT
  CW_E2E_DIR=$CERTWARDEN_ROOT/tests/e2e
  CW_E2E_EVIDENCE_ROOT=$BATS_TEST_TMPDIR/evidence
  CW_E2E_RUN_DIR=$CW_E2E_EVIDENCE_ROOT/test-run
  CW_E2E_RUN_ID=test-run
  CW_E2E_PROJECT=certwarden-e2e-test-run
  export CW_E2E_ROOT CW_E2E_DIR CW_E2E_EVIDENCE_ROOT CW_E2E_RUN_DIR
  export CW_E2E_RUN_ID CW_E2E_PROJECT
  mkdir -p "$CW_E2E_RUN_DIR" "$BATS_TEST_TMPDIR/bin"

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
    *" ps -a "*)
      printf 'owned-container\n'
      exit 0
      ;;
  esac
fi
if [ "${DOCKER_STUB_FOREIGN:-}" = 1 ]; then
  case " $* " in
    *" ps -a "*)
      printf 'foreign-container\n'
      exit 0
      ;;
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
  . "$CERTWARDEN_ROOT/tests/e2e/harness.sh"
  cw_e2e_defaults
}

@test "harness CLI documents every staged entry point" {
  run "$CERTWARDEN_ROOT/tests/e2e/run.sh" help
  [ "$status" -eq 0 ]
  for command in up doctor drive collect down all; do
    case $output in
    *"$command"*) ;;
    *) return 1 ;;
    esac
  done
}

@test "harness CLI rejects an unknown stage" {
  run "$CERTWARDEN_ROOT/tests/e2e/run.sh" bogus
  [ "$status" -eq 2 ]
}

@test "evidence root is outside make clean scope" {
  case $CW_E2E_EVIDENCE_ROOT in
  *.cache*) return 1 ;;
  esac
  grep -q 'e2e-evidence' "$CERTWARDEN_ROOT/.gitignore"
  run grep -A2 '^clean:' "$CERTWARDEN_ROOT/Makefile"
  [ "$status" -eq 0 ]
  case $output in
  *.cache*) ;;
  *) return 1 ;;
  esac
  case $output in
  *e2e-evidence*) return 1 ;;
  esac
}

@test "issued copy evidence keeps metadata but no private key" {
  ISSUED_JSON=$(jq -n \
    --arg key 'PRIVATE_KEY_SENTINEL' \
    --rawfile chain "$CERTWARDEN_ROOT/tests/fixtures/expiry-cert.pem" \
    '{key: $key, fullchain: $chain, recorded_at: 123}')
  export ISSUED_JSON
  cw_etcdctl() {
    case " $* " in
    *" --write-out=json "*) printf '%s' '{"kvs":[{"lease":0}]}' ;;
    *) printf '%s' "$ISSUED_JSON" ;;
    esac
  }

  cw_record_issued 1

  [ -f "$CW_E2E_RUN_DIR/issued/1.json" ]
  ! grep -q 'PRIVATE_KEY_SENTINEL' "$CW_E2E_RUN_DIR/issued/1.json"
  ! grep -q 'BEGIN PRIVATE KEY' "$CW_E2E_RUN_DIR/issued/1.json"
  run jq -e '
    .recorded_at == 123
    and .key_bytes > 0
    and .fullchain_bytes > 0
    and (.fullchain_sha256 | length) > 0
    and .lease == 0
  ' "$CW_E2E_RUN_DIR/issued/1.json"
  [ "$status" -eq 0 ]
}

@test "APISIX evidence strips the SSL private key" {
  ADMIN_JSON=$(jq -n \
    --arg key 'APISIX_PRIVATE_KEY_SENTINEL' \
    --rawfile cert "$CERTWARDEN_ROOT/tests/fixtures/expiry-cert.pem" \
    '{value: {id: "1", snis: ["alpha.certwarden.test"], status: 1, cert: $cert, key: $key}}')
  export ADMIN_JSON
  cw_admin_request() {
    printf '%s' "$ADMIN_JSON"
  }

  cw_record_apisix 1

  [ -f "$CW_E2E_RUN_DIR/apisix/ssl-1.json" ]
  ! grep -q 'APISIX_PRIVATE_KEY_SENTINEL' "$CW_E2E_RUN_DIR/apisix/ssl-1.json"
  ! grep -q 'BEGIN PRIVATE KEY' "$CW_E2E_RUN_DIR/apisix/ssl-1.json"
  run jq -e '
    .snis == ["alpha.certwarden.test"]
    and (.cert_sha256 | length) > 0
    and .has_private_key == true
  ' "$CW_E2E_RUN_DIR/apisix/ssl-1.json"
  [ "$status" -eq 0 ]
}

@test "lock evidence records clear and held states" {
  cw_etcdctl() { :; }
  cw_record_lock
  run jq -e '.state == "clear"' "$CW_E2E_RUN_DIR/locks/certwarden.json"
  [ "$status" -eq 0 ]

  cw_etcdctl() { printf 'node-1 123 token'; }
  cw_record_lock
  run jq -e '.state == "held" and (.marker | contains("node-1"))' \
    "$CW_E2E_RUN_DIR/locks/certwarden.json"
  [ "$status" -eq 0 ]
}

@test "admin status parsing separates a JSON body from the HTTP code" {
  cat >"$BATS_TEST_TMPDIR/bin/curl" <<'EOF'
#!/bin/sh
printf '{"key":"/apisix/ssls/1",\n"value":{"cert":"x"}}\n200'
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"

  run cw_admin_status admin /apisix/admin/ssls/1
  [ "$status" -eq 0 ]
  [ "$output" = "200" ]

  run cw_admin_request admin /apisix/admin/ssls/1
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '{"key":"/apisix/ssls/1",\n"value":{"cert":"x"}}')" ]
}

@test "evidence scrub removes private key material" {
  mkdir -p "$CW_E2E_RUN_DIR"
  printf '%s\n' \
    '-----BEGIN PRIVATE KEY-----' \
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' \
    '-----END PRIVATE KEY-----' \
    >"$CW_E2E_RUN_DIR/leak.pem"

  run cw_scrub_evidence
  [ "$status" -ne 0 ]

  [ ! -e "$CW_E2E_RUN_DIR/leak.pem" ]
  grep -q 'private key scan: removed' \
    "$CW_E2E_RUN_DIR/security/private-key-scan.txt"
  grep -q 'leak.pem' "$CW_E2E_RUN_DIR/security/private-key-scan.txt"
  [ "$(cat "$CW_E2E_RUN_DIR/security/private-key-scan.rc")" -eq 1 ]

  run cw_security_gate 0
  [ "$status" -ne 0 ]
}

@test "manifest fails and remains failed when private key material is removed" {
  mkdir -p "$CW_E2E_RUN_DIR"
  printf '%s\n' \
    '-----BEGIN PRIVATE KEY-----' \
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' \
    '-----END PRIVATE KEY-----' \
    >"$CW_E2E_RUN_DIR/leak.pem"

  run cw_manifest_write 0 all
  [ "$status" -ne 0 ]
  run jq -e '
    .result == "failure"
    and .exit_code != 0
    and .security.private_key_scan_rc == 1
    and .security.private_key_scan == "private key scan: removed"
  ' "$CW_E2E_RUN_DIR/manifest.json"
  [ "$status" -eq 0 ]

  # The failure is sticky even though the leaking file is already gone.
  run cw_manifest_write 0 all
  [ "$status" -ne 0 ]
  run jq -e '.result == "failure" and .security.private_key_scan_rc == 1' \
    "$CW_E2E_RUN_DIR/manifest.json"
  [ "$status" -eq 0 ]
}

@test "all failure logging is sanitized before cleanup" {
  CW_E2E_ALL_ACTIVE=1
  CW_E2E_ALL_OWNS=1
  CW_E2E_OWNED=1
  CW_E2E_STARTED=1
  CW_E2E_TMP=$BATS_TEST_TMPDIR/tmp
  export CW_E2E_ALL_ACTIVE CW_E2E_ALL_OWNS CW_E2E_OWNED CW_E2E_STARTED
  export CW_E2E_TMP
  mkdir -p "$CW_E2E_TMP"
  cw_state_write
  cw_compose() {
    case " $* " in
    *" logs "*)
      printf '%s\n' \
        '-----BEGIN PRIVATE KEY-----' \
        'SECRET_KEY_MATERIAL' \
        '-----END PRIVATE KEY-----'
      ;;
    *" down "*) return 1 ;;
    esac
  }

  run cw_all_exit 7
  [ "$status" -ne 0 ]
  case $output in
  *SECRET_KEY_MATERIAL*) return 1 ;;
  esac
  [ -f "$CW_E2E_RUN_DIR/logs/compose.log" ]
  ! grep -q 'SECRET_KEY_MATERIAL' "$CW_E2E_RUN_DIR/logs/compose.log"
}

@test "down log is sanitized before it is retained" {
  CW_E2E_OWNED=1
  CW_E2E_STARTED=1
  export CW_E2E_OWNED CW_E2E_STARTED
  cw_state_write
  cw_compose() {
    printf '%s\n' \
      '-----BEGIN PRIVATE KEY-----' \
      'DOWN_SECRET_MATERIAL' \
      '-----END PRIVATE KEY-----'
    return 0
  }

  run cw_cmd_down
  [ "$status" -eq 0 ]
  [ -f "$CW_E2E_RUN_DIR/down/down.log" ]
  ! grep -q 'DOWN_SECRET_MATERIAL' "$CW_E2E_RUN_DIR/down/down.log"
  ! grep -q 'PRIVATE KEY' "$CW_E2E_RUN_DIR/down/down.log"
}

@test "manifest records cycles, certificates, doctor, and files" {
  mkdir -p "$CW_E2E_RUN_DIR/cycles" "$CW_E2E_RUN_DIR/certificates" \
    "$CW_E2E_RUN_DIR/doctor"
  printf '0\n' >"$CW_E2E_RUN_DIR/cycles/cycle-1.rc"
  printf '2\n' >"$CW_E2E_RUN_DIR/cycles/recovery-issue.rc"
  printf '{"name":"first","sha256":"abc"}\n' \
    >"$CW_E2E_RUN_DIR/certificates/first.json"
  printf '0\n' >"$CW_E2E_RUN_DIR/doctor/doctor.rc"
  printf 'ok: build\n' >"$CW_E2E_RUN_DIR/doctor/doctor.txt"

  cw_manifest_write 0 all

  run jq -e '
    .run_id == "test-run"
    and .project == "certwarden-e2e-test-run"
    and .result == "success"
    and .exit_code == 0
    and (.cycles | length) == 2
    and (.cycles[] | select(.name == "cycle-1") | .rc) == 0
    and (.certificates | length) == 1
    and .doctor.rc == 0
    and (.files | length) > 0
  ' "$CW_E2E_RUN_DIR/manifest.json"
  [ "$status" -eq 0 ]
}

@test "manifest writes large evidence collections without argv overflow" {
  mkdir -p "$CW_E2E_RUN_DIR/bulk" "$CW_E2E_RUN_DIR/cycles"
  printf '0\n' >"$CW_E2E_RUN_DIR/cycles/cycle-1.rc"
  _manifest_bulk_i=0
  while [ "$_manifest_bulk_i" -lt 2500 ]; do
    : >"$CW_E2E_RUN_DIR/bulk/evidence-$_manifest_bulk_i.dat"
    _manifest_bulk_i=$((_manifest_bulk_i + 1))
  done

  cw_manifest_write 0 all

  run jq -e '
    .result == "success"
    and (.files | length) >= 2500
    and (.cycles | length) == 1
    and (.files | all(.[];
      (.path | length) > 0 and (.sha256 | length) == 64))
  ' "$CW_E2E_RUN_DIR/manifest.json"
  [ "$status" -eq 0 ]
}

@test "feature results record duration and timeout" {
  _started_epoch=$(date +%s)
  cw_record_feature timing-check 0 "2026-01-01T00:00:00Z" 120 \
    "$_started_epoch"

  run jq -e '
    .name == "timing-check"
    and .result == "success"
    and .timeout_seconds == 120
    and (.duration_seconds | type) == "number"
    and .duration_seconds >= 0
  ' "$CW_E2E_RUN_DIR/features/timing-check.json"
  [ "$status" -eq 0 ]
}

@test "doctor build check rejects an image different from up metadata" {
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

@test "drive runs a named feature without implicit teardown" {
  CW_E2E_OWNED=1
  CW_E2E_STARTED=1
  export CW_E2E_OWNED CW_E2E_STARTED
  cw_state_write
  cw_feature_issuance() {
    return 0
  }
  cw_cmd_collect() {
    : >"$BATS_TEST_TMPDIR/collect-called"
    return 0
  }
  cw_cmd_down() {
    : >"$BATS_TEST_TMPDIR/down-called"
    return 0
  }

  run cw_cmd_drive issuance

  [ "$status" -eq 0 ]
  [ -e "$BATS_TEST_TMPDIR/collect-called" ]
  [ ! -e "$BATS_TEST_TMPDIR/down-called" ]
}

@test "down removes only the owned compose project and preserves evidence" {
  mkdir -p "$CW_E2E_RUN_DIR/state" "$CW_E2E_RUN_DIR/keep"
  printf 'keep\n' >"$CW_E2E_RUN_DIR/keep/evidence.txt"
  CW_E2E_OWNED=1
  CW_E2E_STARTED=1
  CW_E2E_TMP=$BATS_TEST_TMPDIR/tmp-run
  export CW_E2E_OWNED CW_E2E_STARTED CW_E2E_TMP
  mkdir -p "$CW_E2E_TMP"
  cw_state_write
  : >"$DOCKER_STUB_LOG"

  run cw_cmd_down

  [ "$status" -eq 0 ]
  [ -f "$CW_E2E_RUN_DIR/keep/evidence.txt" ]
  [ -f "$CW_E2E_RUN_DIR/down/down.rc" ]
  run cat "$DOCKER_STUB_LOG"
  case $output in
  *"compose -p certwarden-e2e-test-run"*"down -v --remove-orphans"*) ;;
  *) return 1 ;;
  esac

  # Evidence stays collectable after cleanup, and a second down is a no-op.
  cw_fetch_cert() { return 1; }
  cw_check_etcd() { return 1; }
  cw_collect_logs() { :; }
  cw_doctor() { :; }
  run cw_cmd_collect
  [ "$status" -eq 0 ]
  run jq -e '.command == "collect"' "$CW_E2E_RUN_DIR/manifest.json"
  [ "$status" -eq 0 ]
  : >"$DOCKER_STUB_LOG"
  run cw_cmd_down
  [ "$status" -eq 0 ]
  [ ! -s "$DOCKER_STUB_LOG" ]
}

@test "up --new does not inherit ports or prefix from prior run state" {
  mkdir -p "$CW_E2E_RUN_DIR/state"
  cat >"$CW_E2E_RUN_DIR/state/env" <<'EOF'
CW_E2E_RUN_ID='old-run'
CW_E2E_PROJECT='certwarden-e2e-old-run'
CW_E2E_OWNED='0'
CW_E2E_STARTED='0'
CW_E2E_TMP='/tmp/old-run'
CW_E2E_PEBBLE_PORT='34567'
CW_E2E_RUN_PREFIX='cluster-'
CW_E2E_TOPOLOGY='single-host-3-node-simulation'
EOF
  cw_up_start() {
    printf '%s|%s\n' "$CW_E2E_PEBBLE_PORT" \
      "${CW_E2E_RUN_PREFIX:-unset}" >"$BATS_TEST_TMPDIR/up-env"
    return 0
  }

  run cw_cmd_up --new

  [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/up-env")" = '24000|unset' ]
  case $CW_E2E_RUN_ID in
  cluster-*) return 1 ;;
  esac
}

@test "up --new refuses to replace an active run" {
  CW_E2E_RUN_DIR=$BATS_TEST_TMPDIR/active-run
  CW_E2E_RUN_ID=active-run
  CW_E2E_PROJECT=certwarden-e2e-active-run
  CW_E2E_OWNED=1
  CW_E2E_STARTED=1
  export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT
  export CW_E2E_OWNED CW_E2E_STARTED
  mkdir -p "$CW_E2E_RUN_DIR/state"
  cw_state_write
  cw_state_index_write
  active_index=$(cat "$CW_E2E_STATE_DIR/current")
  cw_up_start() {
    : >"$BATS_TEST_TMPDIR/up-start-called"
    return 0
  }

  run cw_cmd_up --new

  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/up-start-called" ]
  [ "$(cat "$CW_E2E_STATE_DIR/current")" = "$active_index" ]
}

@test "all leaves a pre-existing active run untouched" {
  CW_E2E_RUN_DIR=$BATS_TEST_TMPDIR/active-run
  CW_E2E_RUN_ID=active-run
  CW_E2E_PROJECT=certwarden-e2e-active-run
  CW_E2E_OWNED=1
  CW_E2E_STARTED=1
  export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT
  export CW_E2E_OWNED CW_E2E_STARTED
  mkdir -p "$CW_E2E_RUN_DIR/state"
  cw_state_write
  cw_state_index_write
  cw_cmd_collect() {
    : >"$BATS_TEST_TMPDIR/collect-called"
    return 0
  }
  cw_cmd_down() {
    : >"$BATS_TEST_TMPDIR/down-called"
    return 0
  }
  cw_manifest_write() {
    : >"$BATS_TEST_TMPDIR/manifest-called"
    return 0
  }

  run cw_cmd_all

  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/collect-called" ]
  [ ! -e "$BATS_TEST_TMPDIR/down-called" ]
  [ ! -e "$BATS_TEST_TMPDIR/manifest-called" ]
  [ -f "$CW_E2E_STATE_DIR/current" ]
}

@test "all does not collect or clean a foreign compose project" {
  export DOCKER_STUB_FOREIGN=1
  cw_cmd_collect() {
    : >"$BATS_TEST_TMPDIR/collect-called"
    return 0
  }
  cw_cmd_down() {
    : >"$BATS_TEST_TMPDIR/down-called"
    return 0
  }

  run cw_cmd_all

  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/collect-called" ]
  [ ! -e "$BATS_TEST_TMPDIR/down-called" ]
}

@test "up refuses to adopt a foreign compose project" {
  CW_E2E_OWNED=0
  CW_E2E_STARTED=0
  export CW_E2E_OWNED CW_E2E_STARTED
  export DOCKER_STUB_FOREIGN=1
  : >"$DOCKER_STUB_LOG"

  run cw_cmd_up --new

  [ "$status" -ne 0 ]
  run cat "$DOCKER_STUB_LOG"
  case $output in
  *"compose -p"*" build"* | *"compose -p"*" up"*) return 1 ;;
  esac
}

@test "keep cycle blanks ACME and uses a zero renewal threshold" {
  cw_run_cycle() {
    printf '%s\n' "$@" >"$BATS_TEST_TMPDIR/keep-cycle.args"
    return 0
  }

  run cw_run_cycle_keep keep-test

  [ "$status" -eq 0 ]
  grep -Fx 'RENEW_THRESHOLD_DAYS=0' "$BATS_TEST_TMPDIR/keep-cycle.args"
  grep -Fx 'ACME_ACCOUNT_EMAIL=' "$BATS_TEST_TMPDIR/keep-cycle.args"
  grep -Fx 'ACME_SERVER=' "$BATS_TEST_TMPDIR/keep-cycle.args"
  grep -Fx 'APISIX_ADMIN_KEY=e2e-viewer-key' \
    "$BATS_TEST_TMPDIR/keep-cycle.args"
  grep -Fx 'keep-test' "$BATS_TEST_TMPDIR/keep-cycle.args"
}

@test "drive registers domain expansion" {
  cw_run_open() { return 0; }
  cw_cmd_collect() { return 0; }
  cw_manifest_write() { return 0; }
  cw_drive_one() {
    printf '%s %s\n' "$1" "$2" >>"$BATS_TEST_TMPDIR/dispatch.log"
  }
  CW_E2E_STARTED=1
  export CW_E2E_STARTED
  : >"$BATS_TEST_TMPDIR/dispatch.log"

  run cw_cmd_drive domain-expansion

  [ "$status" -eq 0 ]
  grep -q '^domain-expansion cw_feature_domain_expansion$' \
    "$BATS_TEST_TMPDIR/dispatch.log"
}

@test "single restart features renew after preserved-state checks" {
  grep -q 'cw_renew_after_restart' \
    "$CERTWARDEN_ROOT/tests/e2e/lib/features.sh"
}

@test "preserved state comparison accepts equal snapshots and rejects changes" {
  mkdir -p "$CW_E2E_RUN_DIR/persistence"
  cat >"$CW_E2E_RUN_DIR/persistence/before.json" <<'JSON'
{"serving_sha256":"AA:BB","issued_recorded_at":100,"ssl_update_time":200}
JSON
  cat >"$CW_E2E_RUN_DIR/persistence/after.json" <<'JSON'
{"serving_sha256":"AA:BB","issued_recorded_at":100,"ssl_update_time":200}
JSON

  run cw_assert_snapshot_preserved \
    "$CW_E2E_RUN_DIR/persistence/before.json" \
    "$CW_E2E_RUN_DIR/persistence/after.json"
  [ "$status" -eq 0 ]

  jq '.serving_sha256 = "CC:DD"' \
    "$CW_E2E_RUN_DIR/persistence/after.json" \
    >"$CW_E2E_RUN_DIR/persistence/after.tmp"
  mv "$CW_E2E_RUN_DIR/persistence/after.tmp" \
    "$CW_E2E_RUN_DIR/persistence/after.json"
  run cw_assert_snapshot_preserved \
    "$CW_E2E_RUN_DIR/persistence/before.json" \
    "$CW_E2E_RUN_DIR/persistence/after.json"
  [ "$status" -ne 0 ]
  case $output in
  *fingerprint*) ;;
  *) return 1 ;;
  esac

  jq '.serving_sha256 = "AA:BB" | .issued_recorded_at = 101' \
    "$CW_E2E_RUN_DIR/persistence/after.json" \
    >"$CW_E2E_RUN_DIR/persistence/after.tmp"
  mv "$CW_E2E_RUN_DIR/persistence/after.tmp" \
    "$CW_E2E_RUN_DIR/persistence/after.json"
  run cw_assert_snapshot_preserved \
    "$CW_E2E_RUN_DIR/persistence/before.json" \
    "$CW_E2E_RUN_DIR/persistence/after.json"
  [ "$status" -ne 0 ]
  case $output in
  *issued*) ;;
  *) return 1 ;;
  esac
}

@test "reinitialized state requires a new fingerprint and issuance time" {
  mkdir -p "$CW_E2E_RUN_DIR/persistence"
  cat >"$CW_E2E_RUN_DIR/persistence/before.json" <<'JSON'
{"serving_sha256":"AA:BB","issued_recorded_at":100,"ssl_update_time":200}
JSON
  cat >"$CW_E2E_RUN_DIR/persistence/after.json" <<'JSON'
{"serving_sha256":"CC:DD","issued_recorded_at":101,"ssl_update_time":300}
JSON

  run cw_assert_snapshot_reinitialized \
    "$CW_E2E_RUN_DIR/persistence/before.json" \
    "$CW_E2E_RUN_DIR/persistence/after.json"
  [ "$status" -eq 0 ]

  jq '.serving_sha256 = "AA:BB"' \
    "$CW_E2E_RUN_DIR/persistence/after.json" \
    >"$CW_E2E_RUN_DIR/persistence/after.tmp"
  mv "$CW_E2E_RUN_DIR/persistence/after.tmp" \
    "$CW_E2E_RUN_DIR/persistence/after.json"
  run cw_assert_snapshot_reinitialized \
    "$CW_E2E_RUN_DIR/persistence/before.json" \
    "$CW_E2E_RUN_DIR/persistence/after.json"
  [ "$status" -ne 0 ]

  jq '.serving_sha256 = "CC:DD" | .issued_recorded_at = 100' \
    "$CW_E2E_RUN_DIR/persistence/after.json" \
    >"$CW_E2E_RUN_DIR/persistence/after.tmp"
  mv "$CW_E2E_RUN_DIR/persistence/after.tmp" \
    "$CW_E2E_RUN_DIR/persistence/after.json"
  run cw_assert_snapshot_reinitialized \
    "$CW_E2E_RUN_DIR/persistence/before.json" \
    "$CW_E2E_RUN_DIR/persistence/after.json"
  [ "$status" -ne 0 ]
}

@test "doctor is read-only and records its result" {
  CW_E2E_OWNED=1
  CW_E2E_STARTED=1
  export CW_E2E_OWNED CW_E2E_STARTED
  export DOCKER_STUB_OWNED=1
  cw_state_write
  mkdir -p "$CW_E2E_RUN_DIR/up"
  jq -n '{id: "sha256:testimage"}' >"$CW_E2E_RUN_DIR/up/build.json"
  cw_check_pebble() { return 0; }
  cw_check_challtestsrv() { return 0; }
  cw_check_etcd() { return 0; }
  cw_check_apisix() { return 0; }
  cw_admin_status() {
    case $1 in
    bad) printf '401' ;;
    *) printf '200' ;;
    esac
  }
  cw_port_owner() {
    printf '%s %s' "$CW_E2E_PROJECT" stub-container
  }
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
  for forbidden in ' up' ' down' ' stop' ' start' ' restart' ' rm' ' build' \
    ' kill' ' exec'; do
    case $output in
    *"$forbidden"*) return 1 ;;
    esac
  done
}

@test "certificate hostname checks reject mismatches across OpenSSL versions" {
  cw_cert_covers_host \
    "$CERTWARDEN_ROOT/tests/fixtures/expiry-cert.pem" example.com
  run cw_cert_covers_host \
    "$CERTWARDEN_ROOT/tests/fixtures/expiry-cert.pem" other.example
  [ "$status" -ne 0 ]
}
