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
case " $* " in
  *" wait "*)
    printf '%s\n' "${DOCKER_STUB_WAIT_RC:-0}"
    exit "${DOCKER_STUB_WAIT_STATUS:-0}"
    ;;
  *" logs "*)
    printf '%s\n' "${DOCKER_STUB_LOGS:-cycle log}"
    exit 0
    ;;
  *" inspect "*)
    case " $* " in
      *State.Running*) printf '%s\n' "${DOCKER_STUB_RUNNING:-true}" ;;
      *State.ExitCode*) printf '%s\n' "${DOCKER_STUB_WAIT_RC:-0}" ;;
    esac
    exit 0
    ;;
  *" run "*) printf 'stub-container-id\n' ;;
esac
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
  # shellcheck disable=SC1091
  . "$CW_E2E_SCENARIO_DIR/lib.sh"
}

teardown() {
  if [ -n "${TARGET_PID:-}" ]; then
    kill "$TARGET_PID" 2> /dev/null || true
    wait "$TARGET_PID" 2> /dev/null || true
  fi
  for pidfile in "$CW_E2E_RUN_DIR"/scenarios/*/proxy-*.pid; do
    [ -f "$pidfile" ] || continue
    kill "$(cat "$pidfile")" 2> /dev/null || true
  done
}

@test "issue #20 helpers preserve canonical etcd quorum helper semantics" {
  cw_scenario_event helper-order probe "canonical detail"
  run jq -e '
    select(.scenario == "helper-order"
      and .action == "probe"
      and .detail == "canonical detail")
  ' "$CW_E2E_RUN_DIR/scenarios/events.jsonl"
  [ "$status" -eq 0 ]

  cw_scenario20_event helper-order probe '{"namespace":"issue20"}'
  run jq -e '
    select(.event == "probe" and .data.namespace == "issue20")
  ' "$CW_E2E_RUN_DIR/scenarios/helper-order/events.jsonl"
  [ "$status" -eq 0 ]
}

@test "cluster scenario loader registers domain expansion" {
  run command -v cw_scenario_cluster_domain_expansion
  [ "$status" -eq 0 ]
}

@test "domain expansion tier metadata matches its drive entrypoint" {
  run jq -e '
    .schema == 1
    and .scenario == "domain-expansion"
    and .script == "domain-expansion.sh"
    and .tier == "nightly"
    and .manual == true
    and .topology == "single-host-3-node-simulation"
    and .simulation == true
    and (.entrypoints | index("sh tests/e2e/cluster/run.sh drive domain-expansion"))
    and (.assertions | length) > 0
  ' "$CW_E2E_SCENARIO_DIR/domain-expansion.tier.json"
  [ "$status" -eq 0 ]
}

@test "cluster scenario loader registers multi-domain-ha" {
  run command -v cw_scenario_cluster_multi_domain_ha
  [ "$status" -eq 0 ]
}

@test "multi-domain-ha tier metadata matches its drive entrypoint" {
  run jq -e '
    .schema == 1
    and .scenario == "multi-domain-ha"
    and .script == "multi-domain-ha.sh"
    and .issue == 38
    and .tier == "nightly"
    and .manual == true
    and .topology == "single-host-3-node-simulation"
    and .simulation == true
    and (.entrypoints | index("sh tests/e2e/cluster/run.sh drive multi-domain-ha"))
    and (.assertions | length) > 0
  ' "$CW_E2E_SCENARIO_DIR/multi-domain-ha.tier.json"
  [ "$status" -eq 0 ]
}

@test "restart scenarios renew after preserved-state checks" {
  grep -q 'cw_scenario_restart_renew' \
    "$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios/restart-helpers.sh"
  grep -q 'cw_scenario_restart_renew' \
    "$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios/restart-bodies.sh"
}

@test "scenario metadata assigns every #20 scenario a nightly/manual tier" {
  run jq -e '
    .issue == 20
    and .parent == 14
    and .topology == "single-host-3-node-simulation"
    and .simulation == true
    and (.scenarios | length) == 5
    and all(.scenarios[];
      (.name | length) > 0
      and (.script | length) > 0
      and (.tier == "nightly" or .tier == "manual")
      and .pr == false
      and (.timeout_seconds | type) == "number"
      and .timeout_seconds > 0
      and (.timing_sensitive | type) == "boolean"
      and (.description | length) > 0)
  ' "$CW_E2E_SCENARIO_DIR/metadata.json"
  [ "$status" -eq 0 ]

  while read -r script tier; do
    [ -n "$script" ] || continue
    [ -x "$CW_E2E_SCENARIO_DIR/$script" ] || return 1
    grep -q "^# tier: $tier$" "$CW_E2E_SCENARIO_DIR/$script" || return 1
  done << EOF
$(jq -r '.scenarios[] | .script + " " + .tier' \
    "$CW_E2E_SCENARIO_DIR/metadata.json")
EOF
}

@test "scenario metadata names the timing-sensitive APISIX-write case" {
  run jq -e '
    [.scenarios[] | select(.timing_sensitive == true) | .name]
      == ["post-apisix-pre-lock-release"]
  ' "$CW_E2E_SCENARIO_DIR/metadata.json"
  [ "$status" -eq 0 ]
}

@test "scenario tier groups keep the manual timing-sensitive case out of nightly" {
  run cw_cluster_scenario_names nightly
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed '/^$/d' | wc -l)" -eq 4 ]
  ! printf '%s\n' "$output" | grep -qx 'post-apisix-pre-lock-release'

  run cw_cluster_scenario_names manual
  [ "$status" -eq 0 ]
  [ "$output" = 'post-apisix-pre-lock-release' ]

  run cw_cluster_scenario_names all
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed '/^$/d' | wc -l)" -eq 5 ]
  printf '%s\n' "$output" | grep -qx 'post-apisix-pre-lock-release'
}

@test "scenario loader uses an allowlist and never sources entry scripts" {
  mkdir -p "$BATS_TEST_TMPDIR/cluster/scenarios"
  cat > "$BATS_TEST_TMPDIR/cluster/scenarios/entry.sh" << 'EOF'
#!/bin/sh
: > "$BATS_TEST_TMPDIR/entry-was-sourced"
EOF
  CW_E2E_CLUSTER_DIR=$BATS_TEST_TMPDIR/cluster
  export CW_E2E_CLUSTER_DIR

  run cw_cluster_load_scenarios
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/entry-was-sourced" ]
}

@test "base and cluster harnesses do not redefine the same functions" {
  duplicates=$({
    cat "$CERTWARDEN_ROOT/tests/e2e/harness.sh" \
      "$CERTWARDEN_ROOT/tests/e2e/lib"/*.sh \
      "$CERTWARDEN_ROOT/tests/e2e/cluster/harness.sh" \
      "$CERTWARDEN_ROOT/tests/e2e/cluster/lib"/*.sh \
      "$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios"/*.sh
  } | grep -oE '^[a-zA-Z_][a-zA-Z0-9_]*\(\)' | tr -d '()' | sort | uniq -d)
  [ -z "$duplicates" ]
}

@test "nightly selection excludes manual scenarios unless explicitly enabled" {
  grep -q 'cw_cmd_scenario nightly || _cw_nightly_rc=$?' \
    "$CERTWARDEN_ROOT/tests/e2e/cluster/harness.sh"
  grep -q 'cw_cmd_scenario all || _cw_nightly_rc=$?' \
    "$CERTWARDEN_ROOT/tests/e2e/cluster/harness.sh"
  grep -q 'CW_E2E_NIGHTLY_INCLUDE_MANUAL:-0' \
    "$CERTWARDEN_ROOT/tests/e2e/cluster/harness.sh"
  grep -q 'manual_scenarios: ($manual_scenarios == 1)' \
    "$CERTWARDEN_ROOT/tests/e2e/cluster/harness.sh"
  grep -q "CW_E2E_NIGHTLY_INCLUDE_MANUAL: \${{ github.event_name == 'workflow_dispatch' && inputs.tier == 'manual' && '1' || '0' }}" \
    "$CERTWARDEN_ROOT/.github/workflows/e2e-nightly.yml"
}

@test "nightly coverage requires the non-manual scopes and adds cluster-manual for manual tier" {
  workflow=$CERTWARDEN_ROOT/.github/workflows/e2e-nightly.yml
  grep -Fq 'required_scopes="bats,single-node,cluster-pr,cluster-nightly"' \
    "$workflow"
  grep -Fq "CW_E2E_REQUIRE_MANUAL_SCOPE: \${{ github.event_name == 'workflow_dispatch' && inputs.tier == 'manual' && '1' || '0' }}" \
    "$workflow"
  grep -Fq 'if [ "$CW_E2E_REQUIRE_MANUAL_SCOPE" = "1" ]; then' \
    "$workflow"
  grep -Fq 'required_scopes="$required_scopes,cluster-manual"' \
    "$workflow"
  grep -Fq -- '--require-executed "$required_scopes"' "$workflow"
  grep -Fq -- '--tier "${{ inputs.tier || '\''nightly'\'' }}"' "$workflow"
  grep -Fq -- '--single-result artifacts/results/single-node' "$workflow"
  grep -Fq -- '--cluster-result artifacts/results/cluster-matrix' "$workflow"
  grep -Fq -- '--nightly-result artifacts/meta/nightly-run-meta.json' "$workflow"
  grep -Fq -- '--bats-result artifacts/bats/bats-result.json' "$workflow"
}

@test "cluster CLI documents and validates the scenario stage" {
  run "$CERTWARDEN_ROOT/tests/e2e/cluster/run.sh" help
  [ "$status" -eq 0 ]
  case $output in
    *scenario*) ;; *)
      return 1
      ;;
  esac

  run "$CERTWARDEN_ROOT/tests/e2e/cluster/run.sh" scenario
  [ "$status" -eq 2 ]

  run "$CERTWARDEN_ROOT/tests/e2e/cluster/run.sh" scenario ../escape
  [ "$status" -eq 2 ]

  run "$CERTWARDEN_ROOT/tests/e2e/cluster/run.sh" scenario not-a-scenario
  [ "$status" -eq 2 ]
}

@test "detached cycle helper starts a named compose run for one Node" {
  : > "$DOCKER_STUB_LOG"

  cw_scenario_cycle_start sigterm-test b s20-test-b \
    -e CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS=60 -e CERTWARDEN_DOMAINS=test.certwarden.test

  run cat "$DOCKER_STUB_LOG"
  case $output in
    *"compose -p certwarden-e2e-cluster-test-run"*"run -d --no-deps -T --name certwarden-e2e-cluster-test-run-s20-test-b"*"-e CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS=60"*"-e CERTWARDEN_DOMAINS=test.certwarden.test"*"certwarden-b run-cycle"*) ;;
    *) return 1 ;;
  esac
  [ -f "$CW_E2E_RUN_DIR/scenarios/sigterm-test/s20-test-b.container" ]
  [ -f "$CW_E2E_RUN_DIR/scenarios/sigterm-test/s20-test-b.started_at" ]
}

@test "detached cycle signal and wait record kill time, rc, and sanitized log" {
  : > "$DOCKER_STUB_LOG"
  cw_scenario_cycle_start sigterm-test a s20-test-a
  DOCKER_STUB_WAIT_RC=143
  export DOCKER_STUB_WAIT_RC
  DOCKER_STUB_LOGS='cycle interrupted
-----BEGIN PRIVATE KEY-----
SECRET_KEY_MATERIAL
-----END PRIVATE KEY-----'
  export DOCKER_STUB_LOGS

  cw_scenario_cycle_signal sigterm-test s20-test-a TERM
  cw_scenario_cycle_wait sigterm-test s20-test-a 5

  [ "$(cat "$CW_E2E_RUN_DIR/cycles/s20-test-a.rc")" -eq 143 ]
  [ -f "$CW_E2E_RUN_DIR/scenarios/sigterm-test/s20-test-a.kill-TERM.at" ]
  grep -q 'cycle interrupted' "$CW_E2E_RUN_DIR/cycles/s20-test-a.log"
  ! grep -q 'SECRET_KEY_MATERIAL' "$CW_E2E_RUN_DIR/cycles/s20-test-a.log"
  run cat "$DOCKER_STUB_LOG"
  case $output in
    *"kill --signal=TERM certwarden-e2e-cluster-test-run-s20-test-a"*) ;;
    *) return 1 ;;
  esac
  run jq -e '
    .event == "cycle-wait"
    and .data.rc == 143
    and .data.name == "s20-test-a"
  ' "$CW_E2E_RUN_DIR/scenarios/sigterm-test/events.jsonl"
  [ "$status" -eq 0 ]
}

@test "lock snapshot records marker, lease, and TTL without key material" {
  cw_etcdctl() {
    case " $* " in
      *" get /locks/certwarden --print-value-only "*)
        printf 'node-a 42 token'
        ;;
      *" get /locks/certwarden --write-out=json "*)
        printf '%s' '{"kvs":[{"lease":4660}]}'
        ;;
      *" lease timetolive 1234 --write-out=json "*)
        printf '%s' '{"leases":[{"ID":4660,"TTL":1200,"remaining_ttl":1199}]}'
        ;;
      *) return 1 ;;
    esac
  }

  cw_scenario_lock_snapshot sigkill-test before

  run jq -e '
    .state == "held"
    and .marker == "node-a 42 token"
    and .lease == 4660
    and .lease_hex == "1234"
    and .ttl.leases[0].remaining_ttl == 1199
  ' "$CW_E2E_RUN_DIR/scenarios/sigkill-test/lock-before.json"
  [ "$status" -eq 0 ]
  ! grep -q 'PRIVATE KEY' \
    "$CW_E2E_RUN_DIR/scenarios/sigkill-test/lock-before.json"
  [ "$(cat "$CW_E2E_RUN_DIR/scenarios/sigkill-test/lock-before.lease-hex")" = 1234 ]
}

@test "lease cleanup revokes the observed lease instead of waiting" {
  mkdir -p "$CW_E2E_RUN_DIR/scenarios/sigkill-test"
  printf '1234\n' \
    > "$CW_E2E_RUN_DIR/scenarios/sigkill-test/lock-before.lease-hex"
  : > "$DOCKER_STUB_LOG"
  cw_etcdctl() {
    printf 'etcdctl %s\n' "$*" >> "$DOCKER_STUB_LOG"
    case " $* " in
      *" lease revoke 1234 "*) printf 'lease 1234 revoked\n' ;;
      *" get /locks/certwarden --print-value-only "*) : ;;
      *) : ;;
    esac
  }

  cw_scenario_revoke_lock_lease sigkill-test before

  run cat "$DOCKER_STUB_LOG"
  case $output in
    *"etcdctl lease revoke 1234"*) ;;
    *) return 1 ;;
  esac
  [ -f "$CW_E2E_RUN_DIR/scenarios/sigkill-test/lease-revoke-before.txt" ]
}

@test "admin proxy forwards GET and blocks PUT until released" {
  target_port_file=$BATS_TEST_TMPDIR/target.port
  target_log=$BATS_TEST_TMPDIR/target.requests
  : > "$target_log"
  python3 - "$target_port_file" "$target_log" << 'PY' &
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

port_file, request_log = sys.argv[1], sys.argv[2]

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def record(self):
        with open(request_log, "a", encoding="utf-8") as handle:
            handle.write(self.command + "\n")

    def reply(self, code, payload):
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.record()
        self.reply(200, {"value": {"id": "1"}})

    def do_PUT(self):
        self.record()
        length = int(self.headers.get("Content-Length", "0"))
        self.rfile.read(length)
        self.reply(201, {"saved": True})

server = HTTPServer(("127.0.0.1", 0), Handler)
with open(port_file, "w", encoding="ascii") as handle:
    handle.write(str(server.server_port))
server.serve_forever()
PY
  TARGET_PID=$!
  i=0
  while [ ! -s "$target_port_file" ]; do
    i=$((i + 1))
    [ "$i" -le 100 ] || return 1
    sleep 0.05
  done
  target_port=$(cat "$target_port_file")

  port=$(cw_scenario_proxy_start proxytest block-put "$target_port")
  [ -n "$port" ]

  run curl --silent --max-time 2 \
    "http://127.0.0.1:$port/apisix/admin/ssls/1"
  [ "$status" -eq 0 ]
  case $output in
    *'"value"'*) ;;
    *) return 1 ;;
  esac

  run curl --silent --max-time 1 --request PUT --data-binary '{}' \
    "http://127.0.0.1:$port/apisix/admin/ssls/1"
  [ "$status" -eq 28 ]

  touch "$CW_E2E_RUN_DIR/scenarios/proxytest/proxy-block-put.release"
  run curl --silent --max-time 2 --output /dev/null --write-out '%{http_code}' \
    --request PUT --data-binary '{}' \
    "http://127.0.0.1:$port/apisix/admin/ssls/1"
  [ "$status" -eq 0 ]
  [ "$output" = 503 ]

  grep -q 'GET' "$target_log"
  ! grep -q 'PUT' "$target_log"
  cw_scenario_proxy_stop proxytest block-put
}

@test "admin proxy can hold a PUT response after APISIX received it" {
  target_port_file=$BATS_TEST_TMPDIR/target.port
  target_log=$BATS_TEST_TMPDIR/target.requests
  : > "$target_log"
  python3 - "$target_port_file" "$target_log" << 'PY' &
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

port_file, request_log = sys.argv[1], sys.argv[2]

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def do_PUT(self):
        length = int(self.headers.get("Content-Length", "0"))
        self.rfile.read(length)
        with open(request_log, "a", encoding="utf-8") as handle:
            handle.write("PUT\n")
        body = json.dumps({"saved": True}).encode()
        self.send_response(201)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

server = HTTPServer(("127.0.0.1", 0), Handler)
with open(port_file, "w", encoding="ascii") as handle:
    handle.write(str(server.server_port))
server.serve_forever()
PY
  TARGET_PID=$!
  i=0
  while [ ! -s "$target_port_file" ]; do
    i=$((i + 1))
    [ "$i" -le 100 ] || return 1
    sleep 0.05
  done
  target_port=$(cat "$target_port_file")

  port=$(cw_scenario_proxy_start proxytest hold-response "$target_port")
  [ -n "$port" ]

  run curl --silent --max-time 1 --request PUT --data-binary '{}' \
    "http://127.0.0.1:$port/apisix/admin/ssls/1"
  [ "$status" -eq 28 ]
  grep -q 'PUT' "$target_log"

  touch "$CW_E2E_RUN_DIR/scenarios/proxytest/proxy-hold-response.release"
  run curl --silent --max-time 2 --output /dev/null --write-out '%{http_code}' \
    --request PUT --data-binary '{}' \
    "http://127.0.0.1:$port/apisix/admin/ssls/1"
  [ "$status" -eq 0 ]
  [ "$output" = 201 ]
  cw_scenario_proxy_stop proxytest hold-response
}
@test "scenario lock reads distinguish etcd failure from a clear lock" {
  cw_etcdctl() { return 1; }
  run cw_scenario_lock_value
  [ "$status" -ne 0 ]

  cw_etcdctl() { return 0; }
  run cw_scenario_lock_value
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "scenario serial lock is idempotent and releases" {
  CW_E2E_STATE_DIR=$BATS_TEST_TMPDIR/serial-state
  export CW_E2E_STATE_DIR
  mkdir -p "$CW_E2E_STATE_DIR"

  cw_scenario_serial_lock
  [ "${CW_SCENARIO_SERIAL_HELD:-0}" = 1 ]
  [ -f "$CW_E2E_STATE_DIR/scenario.lock" ]
  cw_scenario_serial_lock
  [ "${CW_SCENARIO_SERIAL_HELD:-0}" = 1 ]

  cw_scenario_serial_unlock
  [ "${CW_SCENARIO_SERIAL_HELD:-0}" = 0 ]
}

@test "each #20 scenario has per-scenario tier metadata for #23" {
  count=0
  for file in "$CW_E2E_SCENARIO_DIR"/*.tier.json; do
    [ -f "$file" ] || continue
    [ "$(jq -r '.issue // empty' "$file")" = 20 ] || continue
    count=$((count + 1))
    run jq -e --argjson issue 20 '
      .schema == 1
      and .issue == $issue
      and (.scenario | length) > 0
      and (.tier == "nightly" or .tier == "manual")
      and .manual == true
      and .topology == "single-host-3-node-simulation"
      and .simulation == true
      and (.entrypoints | length) > 0
      and (.faults | length) > 0
      and (.assertions | length) > 0
    ' "$file"
    [ "$status" -eq 0 ] || return 1

    scenario=$(jq -r '.scenario' "$file")
    tier=$(jq -r '.tier' "$file")
    expected=$(jq -r --arg name "$scenario" \
      '.scenarios[] | select(.name == $name) | .tier' \
      "$CW_E2E_SCENARIO_DIR/metadata.json")
    [ -n "$expected" ] || return 1
    [ "$tier" = "$expected" ] || return 1
  done
  [ "$count" -eq 5 ]
}

@test "multi-domain-ha cleanup checks held locks before deleting resources" {
  calls=$BATS_TEST_TMPDIR/md-cleanup-calls
  : > "$calls"
  cw_etcdctl() {
    printf 'etcdctl %s\n' "$*" >> "$calls"
    if [ "${1:-}" = get ] && [ "${2:-}" = /locks/certwarden/2 ]; then
      printf 'other-holder\n'
      return 0
    fi
    return 0
  }
  cw_cluster_admin_request_for() {
    printf 'admin-get %s %s\n' "$1" "$3" >> "$calls"
    printf '{"list":[]}\n'
  }
  cw_cluster_admin_delete_for() {
    printf 'admin-delete %s %s\n' "$1" "$3" >> "$calls"
    printf '200\n'
  }

  run cw_multi_domain_cleanup
  [ "$status" -ne 0 ]
  ! grep -q '^admin-delete ' "$calls"
  ! grep -q '^etcdctl del ' "$calls"
}
