#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  COVERAGE=$CERTWARDEN_ROOT/tests/e2e/coverage.sh
  BATS_COVERAGE=$CERTWARDEN_ROOT/tests/e2e/bats-coverage.json
  EVIDENCE=$BATS_TEST_TMPDIR/evidence
  CLUSTER_RUN=$EVIDENCE/cluster-test
  SINGLE_RUN=$EVIDENCE/single-test
  OUT=$BATS_TEST_TMPDIR/coverage
  mkdir -p "$CLUSTER_RUN/features" "$CLUSTER_RUN/scenarios" \
    "$SINGLE_RUN/features" "$OUT"
  write_clean_run "$CLUSTER_RUN" cluster-test
  write_clean_run "$SINGLE_RUN" single-test
}

write_clean_run() {
  _run=$1
  _run_id=$2
  mkdir -p "$_run/security"
  printf '0\n' >"$_run/security/private-key-scan.rc"
  printf 'private key scan: clean\n' \
    >"$_run/security/private-key-scan.txt"
  jq -n --arg run_id "$_run_id" \
    '{run_id: $run_id, command: "all", result: "success",
      exit_code: 0,
      security: {private_key_scan_rc: 0,
        private_key_scan: "private key scan: clean"}}' \
    >"$_run/manifest.json"
}

write_feature() {
  _run=$1
  _name=$2
  _result=$3
  jq -n --arg name "$_name" --arg result "$_result" \
    '{name: $name, result: $result,
      rc: (if $result == "success" then 0 else 1 end),
      started_at: "2026-01-01T00:00:00Z",
      finished_at: "2026-01-01T00:01:00Z",
      duration_seconds: 12, timeout_seconds: 180}' \
    >"$_run/features/$_name.json"
}

write_scenario_result() {
  _run=$1
  _name=$2
  _result=$3
  mkdir -p "$_run/scenarios/$_name"
  jq -n --arg name "$_name" --arg result "$_result" \
    --argjson duration "${4:-12}" --argjson timeout "${5:-180}" \
    '{name: $name, result: $result, duration_seconds: $duration,
      timeout_seconds: $timeout}' \
    >"$_run/scenarios/$_name/result.json"
}

write_all_scenarios_passed() {
  _include_manual=${1:-true}
  for _name in $(jq -r '.layers["single-node"] | keys[]' "$BATS_COVERAGE"); do
    write_feature "$SINGLE_RUN" "$_name" success
  done
  for _name in $(jq -r '.layers["single-host-cluster-simulation"] | keys[]' \
    "$BATS_COVERAGE"); do
    if [ "$_include_manual" = false ] &&
      [ "$_name" = post-apisix-pre-lock-release ]; then
      continue
    fi
    write_feature "$CLUSTER_RUN" "$_name" success
  done
  printf 'success\n' >"$BATS_TEST_TMPDIR/bats-result"
}

@test "coverage marks executed PR and nightly scenarios and leaves the rest unverified" {
  write_feature "$CLUSTER_RUN" contention success
  write_feature "$CLUSTER_RUN" etcd-one-member-down success
  write_scenario_result "$CLUSTER_RUN" apisix-failure success 30 300
  write_scenario_result "$CLUSTER_RUN" sigterm-active-cycle success 20 180
  write_feature "$CLUSTER_RUN" cluster-restart-process success
  write_feature "$SINGLE_RUN" issuance success
  printf 'success\n' >"$BATS_TEST_TMPDIR/bats-result"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --single-run "$SINGLE_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --output-dir "$OUT" \
    --tier nightly \
    --timeout-seconds 3600 \
    --duration-seconds 123
  [ "$status" -eq 0 ]
  [ -f "$OUT/coverage.json" ]
  [ -f "$OUT/coverage.md" ]

  run jq -e '
    .schema == 1
    and .workflow.tier == "nightly"
    and .workflow.timeout_seconds == 3600
    and .workflow.duration_seconds == 123
    and .tiers.bats.result == "passed"
    and .tiers.real_3_host.result == "unverified"
    and .tiers.cloudflare_le_staging.result == "unverified"
    and (.scenarios[] | select(.name == "contention")
      | .result == "passed" and .tier == "pr"
        and .duration_seconds == 12 and .timeout_seconds == 180
        and (.bats | index("tests/e2e_cluster_scenarios.bats"))
        and .layer == "single-host-cluster-simulation")
    and (.scenarios[] | select(.name == "apisix-failure")
      | .result == "passed" and .tier == "nightly"
        and .duration_seconds == 30 and .timeout_seconds == 300)
    and (.scenarios[] | select(.name == "sigterm-active-cycle")
      | .result == "passed" and .issue == 20)
    and (.scenarios[] | select(.name == "cluster-restart-process")
      | .result == "passed" and .issue == 23)
    and (.scenarios[] | select(.name == "etcd-quorum-loss")
      | .result == "unverified")
    and (.scenarios[] | select(.name == "issuance")
      | .result == "passed" and .layer == "single-node"
        and .duration_seconds == 12 and .timeout_seconds == 180
        and (.bats | index("tests/e2e_harness.bats")))
    and (.scenarios[] | select(.name == "renewal")
      | .result == "unverified" and .layer == "single-node")
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]

  grep -q 'Real 3-host' "$OUT/coverage.md"
  grep -q 'unverified' "$OUT/coverage.md"
  grep -q '^| contention | passed |' "$OUT/coverage.md"
  ! grep -Eq 'Real 3-host[^|]*\|[^|]*passed' "$OUT/coverage.md"
}

@test "coverage registers domain expansion in both layers" {
  write_feature "$SINGLE_RUN" domain-expansion success
  write_feature "$CLUSTER_RUN" domain-expansion success

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --single-run "$SINGLE_RUN" \
    --cluster-run "$CLUSTER_RUN" \
    --output-dir "$OUT"
  [ "$status" -eq 0 ]

  run jq -e '
    .tiers.single_node.registered == 8
    and .tiers.single_host_cluster_simulation.registered == 23
    and .pr.registered == 14
    and .nightly.registered == 17
    and (.scenarios[] | select(.name == "domain-expansion"
      and .layer == "single-node") | .result == "passed")
    and (.scenarios[] | select(.name == "domain-expansion"
      and .layer == "single-host-cluster-simulation")
      | .result == "passed")
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage fills missing scenario timing from feature evidence" {
  write_feature "$CLUSTER_RUN" keep success
  mkdir -p "$CLUSTER_RUN/scenarios/keep"
  jq -n '{name: "keep", rc: 0}' \
    >"$CLUSTER_RUN/scenarios/keep/result.json"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --output-dir "$OUT"
  [ "$status" -eq 0 ]

  run jq -e '
    .scenarios[]
    | select(.name == "keep" and .layer == "single-host-cluster-simulation")
    | .result == "passed"
      and .duration_seconds == 12
      and .timeout_seconds == 180
      and .evidence == "scenarios/keep/result.json"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage uses per-scenario Bats ownership instead of the suite result" {
  jq -n '{schema: 1, layers: {
    "single-host-cluster-simulation": {
      contention: ["tests/e2e_cluster_scenarios.bats"]
    }
  }}' >"$BATS_TEST_TMPDIR/bats-map.json"
  write_feature "$CLUSTER_RUN" contention success
  write_feature "$CLUSTER_RUN" keep success
  printf 'success\n' >"$BATS_TEST_TMPDIR/bats-result"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --bats-coverage "$BATS_TEST_TMPDIR/bats-map.json" \
    --output-dir "$OUT"
  [ "$status" -eq 0 ]

  run jq -e '
    (.scenarios[] | select(.name == "contention")
      | .bats == ["tests/e2e_cluster_scenarios.bats"])
    and (.scenarios[] | select(.name == "keep"
      and .layer == "single-host-cluster-simulation")
      | .bats == [])
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
  grep -q '^| contention | passed | tests/e2e_cluster_scenarios.bats |' \
    "$OUT/coverage.md"
  grep -q '^| keep | unverified | - |' "$OUT/coverage.md"
}

@test "Bats coverage map names existing tests for every registered scenario" {
  run jq -e '
    .schema == 1
    and (.layers["single-node"] | length) == 8
    and (.layers["single-host-cluster-simulation"] | length) == 23
    and .layers["single-node"]["domain-expansion"]
    and .layers["single-host-cluster-simulation"]["domain-expansion"]
    and .layers["single-host-cluster-simulation"]["multi-domain-ha"]
    and (.layers["single-node"].keep
      | index("tests/e2e_cluster_harness.bats") | not)
    and (.layers["single-host-cluster-simulation"].keep
      | index("tests/e2e_cluster_harness.bats") != null)
    and (.layers["single-host-cluster-simulation"].renewal
      | index("tests/e2e_cluster_harness.bats") != null)
  ' "$BATS_COVERAGE"
  [ "$status" -eq 0 ]
  for file in $(jq -r '.layers[][][]' "$BATS_COVERAGE"); do
    [ -f "$CERTWARDEN_ROOT/$file" ] || return 1
  done

  run sh "$COVERAGE" \
    --evidence-root "$BATS_TEST_TMPDIR/empty" \
    --output-dir "$OUT"
  [ "$status" -eq 0 ]
  run jq -e 'all(.scenarios[]; (.bats | length) > 0)' \
    "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage fails when a run reports private-key removal" {
  write_feature "$CLUSTER_RUN" contention success
  write_feature "$SINGLE_RUN" issuance success
  jq -n '{result: "failure", security: {
    private_key_scan_rc: 1,
    private_key_scan: "private key scan: removed"
  }}' >"$CLUSTER_RUN/manifest.json"
  printf 'success\n' >"$BATS_TEST_TMPDIR/bats-result"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --single-run "$SINGLE_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --output-dir "$OUT"
  [ "$status" -ne 0 ]

  run jq -e '
    .security.single_host_cluster_simulation.private_key_scan_rc == 1
    and .security.single_host_cluster_simulation.private_key_scan
      == "private key scan: removed"
    and .tiers.single_host_cluster_simulation.result == "failed"
    and .tiers.single_node.result != "failed"
    and .pr.result == "failed"
    and .nightly.result == "failed"
    and (.scenarios[] | select(.name == "contention")
      | .result == "failed" and .asserted_result == "passed")
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
  grep -q 'Private-key scans:.*removed' "$OUT/coverage.md"
}

@test "coverage fails a present run with a missing private-key scan record" {
  rm -f "$CLUSTER_RUN/security/private-key-scan.rc" \
    "$CLUSTER_RUN/security/private-key-scan.txt"
  write_feature "$CLUSTER_RUN" contention success

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --output-dir "$OUT"
  [ "$status" -ne 0 ]

  run jq -e '
    .security.single_host_cluster_simulation.private_key_scan_rc != 0
    and .security.single_host_cluster_simulation.private_key_scan
      == "missing"
    and .tiers.single_host_cluster_simulation.result == "failed"
    and (.scenarios[] | select(.name == "contention")
      | .result == "failed" and .asserted_result == "passed")
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage requires final run completion before marking scenarios passed" {
  write_feature "$CLUSTER_RUN" contention success
  jq -n '{result: "failure", exit_code: 1, security: {
    private_key_scan_rc: 0, private_key_scan: "private key scan: clean"
  }}' >"$CLUSTER_RUN/manifest.json"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --output-dir "$OUT"
  [ "$status" -ne 0 ]

  run jq -e '
    .runs.single_host_cluster_simulation.complete == false
    and .runs.single_host_cluster_simulation.manifest_result == "failure"
    and .tiers.single_host_cluster_simulation.result == "failed"
    and (.scenarios[] | select(.name == "contention")
      | .result == "failed" and .asserted_result == "passed")
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage consumes the nightly generator result and gates the report" {
  write_feature "$CLUSTER_RUN" contention success
  jq -n '{result: "failure", rc: 1}' \
    >"$BATS_TEST_TMPDIR/nightly-result.json"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --nightly-result "$BATS_TEST_TMPDIR/nightly-result.json" \
    --output-dir "$OUT"
  [ "$status" -ne 0 ]

  run jq -e '
    .workflow.nightly_result.present == true
    and .workflow.nightly_result.result == "failure"
    and .workflow.nightly_result.rc == 1
    and .tiers.single_host_cluster_simulation.result == "failed"
    and (.scenarios[] | select(.name == "contention")
      | .result == "failed" and .asserted_result == "passed")
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage fails explicit missing run paths instead of ignoring them" {
  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --single-run "$BATS_TEST_TMPDIR/no-such-run" \
    --output-dir "$OUT"
  [ "$status" -ne 0 ]
  case $output in
  *'does not exist'*) ;;
  *) return 1 ;;
  esac

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$BATS_TEST_TMPDIR/no-such-cluster" \
    --output-dir "$OUT"
  [ "$status" -ne 0 ]
}

@test "coverage fails generator or job failures even when cluster evidence is absent" {
  jq -n '{result: "failure", rc: 1}' \
    >"$BATS_TEST_TMPDIR/nightly-result.json"
  mkdir -p "$BATS_TEST_TMPDIR/empty"

  run sh "$COVERAGE" \
    --evidence-root "$BATS_TEST_TMPDIR/empty" \
    --nightly-result "$BATS_TEST_TMPDIR/nightly-result.json" \
    --output-dir "$OUT"
  [ "$status" -ne 0 ]
  run jq -e '
    .tiers.single_host_cluster_simulation.result == "failed"
    and .nightly.result == "failed"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]

  printf 'failure\n' >"$BATS_TEST_TMPDIR/single-job"
  run sh "$COVERAGE" \
    --evidence-root "$BATS_TEST_TMPDIR/empty" \
    --single-result "$BATS_TEST_TMPDIR/single-job" \
    --output-dir "$OUT"
  [ "$status" -ne 0 ]
  run jq -e '
    .workflow.single_node_result.result == "failure"
    and .tiers.single_node.result == "failed"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage requires a final cleanup or one-shot completion command" {
  write_feature "$CLUSTER_RUN" contention success
  jq -n '{command: "drive", result: "success", exit_code: 0,
    security: {private_key_scan_rc: 0,
      private_key_scan: "private key scan: clean"}}' \
    >"$CLUSTER_RUN/manifest.json"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --output-dir "$OUT"
  [ "$status" -ne 0 ]

  run jq -e '
    .runs.single_host_cluster_simulation.complete == false
    and (.scenarios[] | select(.name == "contention")
      | .result == "failed" and .asserted_result == "passed")
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage reports an executed failure as failed, never passed" {
  write_feature "$CLUSTER_RUN" contention failure

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --output-dir "$OUT"
  [ "$status" -ne 0 ]

  run jq -e '
    (.scenarios[] | select(.name == "contention") | .result == "failed")
    and (.scenarios[] | select(.name == "keep") | .result == "unverified")
    and .tiers.single_host_cluster_simulation.result == "failed"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage with no evidence marks every tier and scenario unverified" {
  run sh "$COVERAGE" \
    --evidence-root "$BATS_TEST_TMPDIR/empty" \
    --output-dir "$OUT"
  [ "$status" -eq 0 ]

  run jq -e '
    .tiers.bats.result == "unverified"
    and .tiers.single_node.result == "unverified"
    and .tiers.single_host_cluster_simulation.result == "unverified"
    and .tiers.real_3_host.result == "unverified"
    and .tiers.cloudflare_le_staging.result == "unverified"
    and (.scenarios | length) > 0
    and all(.scenarios[]; .result == "unverified")
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage consumes all metadata formats and both execution tiers" {
  run sh "$COVERAGE" \
    --evidence-root "$BATS_TEST_TMPDIR/empty" \
    --output-dir "$OUT"
  [ "$status" -eq 0 ]

  run jq -e '
    ([.scenarios[] | select(.issue == 19)] | length) == 2
    and ([.scenarios[] | select(.issue == 20)] | length) == 5
    and ([.scenarios[] | select(.issue == 21)] | length) == 3
    and ([.scenarios[] | select(.issue == 23)] | length) >= 5
    and ([.scenarios[] | select(.tier == "pr")] | length) >= 6
    and ([.scenarios[] | select(.tier == "nightly")] | length) >= 10
    and (.scenarios[] | select(.name == "etcd-one-member-down")
      | .tier == "pr" and .issue == 21)
    and (.scenarios[] | select(.name == "post-apisix-pre-lock-release")
      | .tier == "manual" and .timeout_seconds == 240)
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}
@test "PR registration includes the one-member etcd check run by drive all" {
  run jq -e '
    .tier == "pr"
    and (.scenarios[] | select(.name == "etcd-one-member-down")
      | .issue == 21 and .drive == "etcd-one-member-down")
  ' "$CERTWARDEN_ROOT/tests/e2e/cluster/scenarios/pr-registration.json"
  [ "$status" -eq 0 ]

  run sh "$COVERAGE" \
    --evidence-root "$BATS_TEST_TMPDIR/empty" \
    --output-dir "$OUT"
  [ "$status" -eq 0 ]
  run jq -e '
    .scenarios[] | select(.name == "etcd-one-member-down")
    | .tier == "pr" and .issue == 21 and .source == "pr-registration"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage falls back to feature evidence when scenario result has no result field" {
  write_feature "$CLUSTER_RUN" contention success
  mkdir -p "$CLUSTER_RUN/scenarios/contention"
  printf '{"leader":"a","nodes":[]}\n' \
    >"$CLUSTER_RUN/scenarios/contention/result.json"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --output-dir "$OUT"
  [ "$status" -eq 0 ]

  run jq -e '
    .scenarios[] | select(.name == "contention")
    | .result == "passed" and .evidence == "features/contention.json"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage strict gate passes when all required scopes passed" {
  write_all_scenarios_passed true

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --single-run "$SINGLE_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --output-dir "$OUT" \
    --require-executed bats,single-node,cluster-pr,cluster-nightly,cluster-manual
  [ "$status" -eq 0 ]

  run jq -e '
    .execution.required_executed
      == ["bats", "single-node", "cluster-pr", "cluster-nightly",
        "cluster-manual"]
    and (.execution.scopes | to_entries | all(.value == "passed"))
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]

  grep -q '^## Required execution scopes$' "$OUT/coverage.md"
  for scope in bats single-node cluster-pr cluster-nightly cluster-manual; do
    grep -q "^| $scope | passed |$" "$OUT/coverage.md"
  done
}

@test "coverage strict gate fails an unverified required scope after writing reports" {
  write_feature "$SINGLE_RUN" issuance success
  printf 'success\n' >"$BATS_TEST_TMPDIR/bats-result"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --single-run "$SINGLE_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --output-dir "$OUT" \
    --require-executed bats,single-node
  [ "$status" -ne 0 ]
  [ -f "$OUT/coverage.json" ]
  [ -f "$OUT/coverage.md" ]

  run jq -e '
    .execution.required_executed == ["bats", "single-node"]
    and .execution.scopes.bats == "passed"
    and .execution.scopes["single-node"] == "failed"
    and .execution.scopes["cluster-pr"] == "not-required"
    and .tiers.single_node.result == "unverified"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]

  grep -q '^| bats | passed |$' "$OUT/coverage.md"
  grep -q '^| single-node | failed |$' "$OUT/coverage.md"
}

@test "coverage strict gate fails a failed entry after writing reports" {
  write_all_scenarios_passed true
  write_feature "$SINGLE_RUN" issuance failure

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --single-run "$SINGLE_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --output-dir "$OUT" \
    --require-executed bats,single-node
  [ "$status" -ne 0 ]
  [ -f "$OUT/coverage.json" ]
  [ -f "$OUT/coverage.md" ]

  run jq -e '
    .execution.scopes.bats == "passed"
    and .execution.scopes["single-node"] == "failed"
    and (.scenarios[] | select(.name == "issuance"
      and .layer == "single-node") | .result == "failed")
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]

  grep -q '^| single-node | failed |$' "$OUT/coverage.md"
}

@test "coverage without require-executed preserves unverified success behavior" {
  write_feature "$SINGLE_RUN" issuance success
  printf 'success\n' >"$BATS_TEST_TMPDIR/bats-result"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --single-run "$SINGLE_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --output-dir "$OUT"
  [ "$status" -eq 0 ]

  run jq -e '
    .execution.required_executed == []
    and (.execution.scopes | to_entries | all(.value == "not-required"))
    and .tiers.single_node.result == "unverified"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]

  grep -q 'No required scopes (report-only).' "$OUT/coverage.md"
}

@test "coverage rejects invalid empty unknown and blocked required scopes" {
  run sh "$COVERAGE" \
    --evidence-root "$BATS_TEST_TMPDIR/empty" \
    --output-dir "$OUT" \
    --require-executed
  [ "$status" -ne 0 ]

  for scopes in "" ",," "bats," ",bats" "bats,,single-node" bogus \
    real-3-host cloudflare-le-staging real_3_host cloudflare_le_staging; do
    rm -f "$OUT/coverage.json" "$OUT/coverage.md"
    run sh "$COVERAGE" \
      --evidence-root "$BATS_TEST_TMPDIR/empty" \
      --output-dir "$OUT" \
      --require-executed "$scopes"
    [ "$status" -ne 0 ]
    [ ! -f "$OUT/coverage.json" ]
    [ ! -f "$OUT/coverage.md" ]
  done
}

@test "coverage bats scope fails when the Bats result is missing" {
  run sh "$COVERAGE" \
    --evidence-root "$BATS_TEST_TMPDIR/empty" \
    --output-dir "$OUT" \
    --require-executed bats
  [ "$status" -ne 0 ]
  [ -f "$OUT/coverage.json" ]
  [ -f "$OUT/coverage.md" ]

  run jq -e '
    .tiers.bats.result == "unverified"
    and .execution.required_executed == ["bats"]
    and .execution.scopes.bats == "failed"
    and .execution.scopes["single-node"] == "not-required"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]

  grep -q '^| bats | failed |$' "$OUT/coverage.md"
}

@test "coverage bats scope requires Bats ownership for every scenario" {
  write_all_scenarios_passed true
  jq -n '{schema: 1, layers: {
    "single-node": {
      issuance: ["tests/e2e_harness.bats"]
    },
    "single-host-cluster-simulation": {
      contention: ["tests/e2e_cluster_scenarios.bats"]
    }
  }}' >"$BATS_TEST_TMPDIR/bats-map.json"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --single-run "$SINGLE_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --bats-coverage "$BATS_TEST_TMPDIR/bats-map.json" \
    --output-dir "$OUT" \
    --require-executed bats
  [ "$status" -ne 0 ]

  run jq -e '
    .tiers.bats.result == "passed"
    and .execution.scopes.bats == "failed"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
}

@test "coverage scheduled nightly selection excludes unverified manual until required" {
  write_all_scenarios_passed false

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --single-run "$SINGLE_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --output-dir "$OUT" \
    --require-executed bats,single-node,cluster-pr,cluster-nightly
  [ "$status" -eq 0 ]

  run jq -e '
    .execution.scopes.bats == "passed"
    and .execution.scopes["single-node"] == "passed"
    and .execution.scopes["cluster-pr"] == "passed"
    and .execution.scopes["cluster-nightly"] == "passed"
    and .execution.scopes["cluster-manual"] == "not-required"
    and (.scenarios[] | select(.name == "post-apisix-pre-lock-release")
      | .result == "unverified")
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]

  grep -q '^| cluster-nightly | passed |$' "$OUT/coverage.md"
  ! grep -q '^| cluster-manual |' "$OUT/coverage.md"

  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --single-run "$SINGLE_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --output-dir "$OUT" \
    --require-executed bats,single-node,cluster-pr,cluster-nightly,cluster-manual
  [ "$status" -ne 0 ]

  run jq -e '
    (.execution.scopes | to_entries | map(select(.key != "cluster-manual"))
      | all(.value == "passed"))
    and .execution.scopes["cluster-manual"] == "failed"
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
  grep -q '^| cluster-manual | failed |$' "$OUT/coverage.md"

  write_feature "$CLUSTER_RUN" post-apisix-pre-lock-release success
  run sh "$COVERAGE" \
    --evidence-root "$EVIDENCE" \
    --cluster-run "$CLUSTER_RUN" \
    --single-run "$SINGLE_RUN" \
    --bats-result "$BATS_TEST_TMPDIR/bats-result" \
    --output-dir "$OUT" \
    --require-executed bats,single-node,cluster-pr,cluster-nightly,cluster-manual
  [ "$status" -eq 0 ]

  run jq -e '
    .execution.scopes["cluster-manual"] == "passed"
    and (.execution.scopes | to_entries | all(.value == "passed"))
  ' "$OUT/coverage.json"
  [ "$status" -eq 0 ]
  grep -q '^| cluster-manual | passed |$' "$OUT/coverage.md"
}
