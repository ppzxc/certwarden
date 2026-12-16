#!/bin/sh
# Static contract for #19 failure-recovery scenarios and their tier metadata.
# Scenario behavior is exercised through the cluster E2E seam; this file keeps
# the scenario/entry-point/metadata/fault-injection boundary explicit.
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

fail() {
  printf 'cluster scenarios: %s\n' "$*" >&2
  exit 1
}

scenario_dir=$root/tests/e2e/cluster/scenarios
[ -d "$scenario_dir" ] || fail "missing $scenario_dir"

for name in apisix-failure ca-dns-failure; do
  function_name=$(printf '%s' "$name" | tr '-' '_')
  script=$scenario_dir/$name.sh
  metadata=$scenario_dir/$name.tier.json
  [ -f "$script" ] || fail "missing $script"
  [ -f "$metadata" ] || fail "missing $metadata"

  jq -e --arg name "$name" '
    .schema == 1
    and .scenario == $name
    and .issue == 19
    and .tier == "nightly"
    and .manual == true
    and .topology == "single-host-3-node-simulation"
    and .simulation == true
    and (.entrypoints | type == "array" and length > 0)
    and (.entrypoints | any(.[]; contains("run.sh drive")))
    and (.dependencies | type == "array" and length > 0)
  ' "$metadata" > /dev/null || fail "$name has invalid tier metadata"

  grep -q "^cw_scenario_${function_name}()" "$script" ||
    fail "$name does not expose its scenario entry function"
  grep -q 'cw_cluster_cycle' "$script" ||
    fail "$name does not drive the real run-cycle CLI"
  grep -Eq 'cw_compose ' "$script" ||
    fail "$name does not use external Compose fault injection"
  grep -q 'cw_scenario_assert_unchanged' "$script" ||
    fail "$name does not assert the no-partial-write invariant"
  grep -q 'cw_scenario_result' "$script" ||
    fail "$name does not write a scenario result"
  grep -q 'private_key_scan' "$script" ||
    fail "$name does not record the private-key scan expectation"

  if grep -Eq 'curl[^\n]*(-X[[:space:]]*(PUT|POST|DELETE)|--request[[:space:]]*(PUT|POST|DELETE))' \
    "$script"; then
    fail "$name writes through Admin instead of the Cycle"
  fi
  if grep -Eq 'etcdctl[[:space:]]+(put|del)|_cw_deploy_|acme\.sh[[:space:]]+--issue|docker[[:space:]]+(kill|pause)' \
    "$script"; then
    fail "$name mutates product internals"
  fi
done

for metadata in "$scenario_dir"/*.tier.json; do
  [ -f "$metadata" ] || continue
  name=$(basename "$metadata" .tier.json)
  script=$(jq -r '.script // empty' "$metadata")
  [ -n "$script" ] || script=$name.sh
  [ -f "$scenario_dir/$script" ] ||
    fail "$metadata has no matching scenario script"
done

grep -q 'cw_scenario_assert_not_serving' \
  "$scenario_dir/apisix-failure.sh" ||
  fail "apisix-failure does not prove the stopped APISIX is not serving"
grep -q 'cw_scenario_keep_cycle' "$scenario_dir/apisix-failure.sh" ||
  fail "apisix-failure does not prove a keep Cycle after restart"
grep -q 'cw_cluster_assert_single_ssl' \
  "$scenario_dir/ca-dns-failure.sh" ||
  fail "ca-dns-failure does not bound SSL writes during failure"
grep -q 'pebble:fault) printf' \
  "$scenario_dir/common.sh" ||
  fail "dependency policy does not pause Pebble"
grep -q 'pebble:restore) printf' \
  "$scenario_dir/common.sh" ||
  fail "dependency policy does not restore paused Pebble"
grep -q 'cw_scenario_dependency_policy' \
  "$scenario_dir/ca-dns-failure.sh" ||
  fail "ca-dns-failure does not use the dependency policy"
# The scenario matches literal shell parameter expansions.
# shellcheck disable=SC2016
grep -q 'pebble pebble "$_cw_cdf_run_baseline" a b' \
  "$scenario_dir/ca-dns-failure.sh" ||
  fail "ca-dns-failure does not isolate the Pebble account state"
grep -q 'challtestsrv challtestsrv' "$scenario_dir/ca-dns-failure.sh" ||
  fail "ca-dns-failure does not exercise the DNS dependency"

grep -q 'apisix-failure' "$root/tests/e2e/cluster/run.sh" ||
  fail "run.sh help does not mention apisix-failure"
grep -q 'ca-dns-failure' "$root/tests/e2e/cluster/run.sh" ||
  fail "run.sh help does not mention ca-dns-failure"
for module in common.sh fingerprint.sh apisix-failure.sh ca-dns-failure.sh domain-expansion.sh multi-domain-ha.sh restart-helpers.sh restart-bodies.sh restart-matrix.sh; do
  grep -q "scenarios/$module" "$root/tests/e2e/cluster/harness.sh" ||
    fail "cluster harness does not load $module"
done
if grep -q 'scenarios/\*\.sh' "$root/tests/e2e/cluster/harness.sh"; then
  fail "cluster harness still sources scenario files by glob"
fi
grep -q 'scenarios/\*\.tier.json' \
  "$root/tests/e2e/cluster/scenarios/README.md" ||
  fail "scenario docs do not describe tier metadata"

printf '%s\n' 'cluster scenarios ok'
