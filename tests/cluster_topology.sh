#!/bin/sh
# Static contract for the test-only three-Node cluster topology.
# The docker/apisix/docker-compose.yml operational template stays one Node.
# jq filters are single-quoted so jq receives their $variables literally.
# shellcheck disable=SC2016
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

fail() {
  printf 'cluster topology: %s\n' "$*" >&2
  exit 1
}

tmp=$(mktemp -d)
cleanup() {
  status=$?
  trap - EXIT INT TERM
  rm -rf "$tmp"
  exit "$status"
}
trap cleanup EXIT INT TERM

if ! docker compose --profile cycle \
  -f "$root/tests/e2e/cluster/compose.yml" \
  config --format json > "$tmp/rendered.json" 2> "$tmp/config.err"; then
  cat "$tmp/config.err" >&2
  fail "cluster compose did not render"
fi

assert_jq() {
  _assert_jq_message=$1
  shift
  jq -e "$@" "$tmp/rendered.json" > /dev/null ||
    fail "$_assert_jq_message"
}

assert_jq 'missing etcd members' \
  '[.services | keys[] | select(test("^etcd[123]$"))] | length == 3'
assert_jq 'missing APISIX instances' \
  '[.services | keys[] | select(test("^apisix[123]$"))] | length == 3'
assert_jq 'missing Certwarden contexts' \
  '[.services | keys[] | select(test("^certwarden-[abc]$"))] | length == 3'
assert_jq 'missing Pebble or challtestsrv' \
  '(.services.pebble != null) and (.services.challtestsrv != null)'
assert_jq 'Certwarden build context must be the repository root' \
  --arg root "$root" \
  '.services["certwarden-a"].build.context == $root'
assert_jq 'cluster Certwarden must build the APISIX target Dockerfile' \
  '.services["certwarden-a"].build.dockerfile == "docker/apisix/Dockerfile"'
assert_jq 'Certwarden contexts must share one built image' \
  '[.services["certwarden-a", "certwarden-b", "certwarden-c"].image]
    | unique == ["certwarden:e2e"]'

for member in etcd1 etcd2 etcd3; do
  assert_jq "$member must be a cluster member" \
    --arg member "$member" '
      (.services[$member].command | join(" ")) as $cmd
      | ($cmd | contains("--initial-cluster=etcd1=http://etcd1:2380,etcd2=http://etcd2:2380,etcd3=http://etcd3:2380"))
        and ($cmd | contains("--initial-cluster-state=new"))
        and ($cmd | contains("--initial-cluster-token=certwarden-e2e-cluster"))
        and ($cmd | contains("--name=" + $member))
        and ($cmd | contains("--listen-client-urls=http://0.0.0.0:2379"))
        and ($cmd | contains("--listen-peer-urls=http://0.0.0.0:2380"))
    '
  assert_jq "$member must have its own data volume" \
    --arg member "$member" '
      [.services[$member].volumes[]? | select(.target == "/var/lib/etcd")]
      | length == 1
    '
done

assert_jq 'etcd data volumes must be distinct' '
  [.services.etcd1.volumes[], .services.etcd2.volumes[],
   .services.etcd3.volumes[]] | map(.source) | unique | length == 3
'

for node in a b c; do
  assert_jq "certwarden-$node must share the cluster endpoint set" \
    --arg node "$node" '
      .services["certwarden-" + $node].environment.CERTWARDEN_ETCD_ENDPOINTS
        == "http://etcd1:2379,http://etcd2:2379,http://etcd3:2379"
    '
  assert_jq "certwarden-$node must share the lock and SSL resource" \
    --arg node "$node" '
      .services["certwarden-" + $node].environment.CERTWARDEN_ETCD_LOCK_KEY
        == "/locks/certwarden"
      and (.services["certwarden-" + $node].environment.CERTWARDEN_APISIX_ADMIN_URL
        | endswith("/apisix/admin/ssls/1"))
    '
  assert_jq "certwarden-$node must use its own APISIX Admin" \
    --arg node "$node" '
      .services["certwarden-" + $node].environment.CERTWARDEN_APISIX_ADMIN_URL
        == ("http://apisix" +
          ({a: "1", b: "2", c: "3"}[$node]) +
          ":9180/apisix/admin/ssls/1")
    '
  assert_jq "certwarden-$node must have independent ACME state" \
    --arg node "$node" '
      [.services["certwarden-" + $node].volumes[]?
       | select(.target == "/var/lib/certwarden/acme") | .source]
      == ["acme-state-" + $node]
    '
done

assert_jq 'cluster services must not use host networking' '
  [.services[] | select(.network_mode == "host")] | length == 0
'
assert_jq 'cluster services must not pin container names' '
  [.services[] | select(has("container_name"))] | length == 0
'
assert_jq 'cluster host ports must bind loopback only' '
  [.services[] | .ports[]? | select(.host_ip != "127.0.0.1")] | length == 0
'
assert_jq 'cluster services must carry the run generation label' '
  all(.services[]; ((.labels // {}) | has("certwarden.e2e.generation")))
'
assert_jq 'cluster volumes must carry the run generation label' '
  all(.volumes[]; ((.labels // {}) | has("certwarden.e2e.generation")))
'
if ! docker compose -f "$root/tests/e2e/compose.yml" \
  config --format json > "$tmp/single.json" 2> "$tmp/single.err"; then
  cat "$tmp/single.err" >&2
  fail "single-node compose did not render"
fi
if ! jq -e '
  [.services[] | .ports[]? | select(.host_ip != "127.0.0.1")] | length == 0
' "$tmp/single.json" > /dev/null; then
  fail "single-node host ports must bind loopback only"
fi
if ! jq -e '
  .services.certwarden.build.dockerfile == "docker/apisix/Dockerfile"
' "$tmp/single.json" > /dev/null; then
  fail "single-node Certwarden must build the APISIX target Dockerfile"
fi
if ! jq -e '
  all(.services[]; ((.labels // {}) | has("certwarden.e2e.generation")))
' "$tmp/single.json" > /dev/null; then
  fail "single-node services must carry the run generation label"
fi
if ! jq -e '
  all(.volumes[]; ((.labels // {}) | has("certwarden.e2e.generation")))
' "$tmp/single.json" > /dev/null; then
  fail "single-node volumes must carry the run generation label"
fi
assert_jq 'Certwarden contexts must stay in compose down volume cleanup' '
  all(.services["certwarden-a", "certwarden-b", "certwarden-c"];
    has("profiles") | not)
'

for host in etcd1 etcd2 etcd3; do
  grep -q -- "- \"http://$host:2379\"" \
    "$root/tests/e2e/cluster/apisix-config.yaml" ||
    fail "APISIX config does not include $host"
done
grep -q 'prefix: /apisix' "$root/tests/e2e/cluster/apisix-config.yaml" ||
  fail "APISIX config does not use the shared /apisix prefix"

for scenario in common contention renewal; do
  [ -f "$root/tests/e2e/cluster/scenarios/$scenario.sh" ] ||
    fail "missing cluster scenario $scenario.sh"
done
grep -q 'scenarios/contention.sh' "$root/tests/e2e/cluster/harness.sh" ||
  fail "cluster harness does not load the contention scenario"
grep -q 'scenarios/renewal.sh' "$root/tests/e2e/cluster/harness.sh" ||
  fail "cluster harness does not load the renewal scenario"
grep -q 'cw_drive_one contention cw_feature_cluster_contention' \
  "$root/tests/e2e/cluster/lib/features.sh" ||
  fail "cluster all does not run contention"
grep -q 'cw_drive_one renewal cw_feature_cluster_renewal' \
  "$root/tests/e2e/cluster/lib/features.sh" ||
  fail "cluster all does not run renewal"

printf '%s\n' 'cluster topology ok'
