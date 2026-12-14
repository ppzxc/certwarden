#!/bin/sh
# The only seam is the rendered one-Node template; no service is started.
# jq filters are single-quoted so jq receives their $variables literally.
# shellcheck disable=SC2016
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

fail() {
  printf 'node template: %s\n' "$*" >&2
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

assert_jq() {
  _assert_jq_message=$1
  shift
  jq -e "$@" "$tmp/rendered.json" > /dev/null ||
    fail "$_assert_jq_message"
}

cat > "$tmp/expected-env.json" << 'EOF'
{
  "LOCK_BACKEND": "etcd",
  "DEPLOY_TARGET": "apisix",
  "AUTO_UPGRADE": "0",
  "DOMAINS": "",
  "CF_Token": "",
  "ACME_ACCOUNT_EMAIL": "",
  "ACME_SERVER": "",
  "ACME_DNS_HOOK": "dns_cf",
  "ACME_DNS_SLEEP": "",
  "CA_BUNDLE": "",
  "RENEW_THRESHOLD_DAYS": "30",
  "ETCD_ENDPOINTS": "http://127.0.0.1:2379",
  "ETCD_LOCK_KEY": "/locks/certwarden",
  "APISIX_ADMIN_URL": "http://127.0.0.1:9180/apisix/admin/ssls/1",
  "APISIX_ADMIN_KEY": "",
  "APISIX_ADMIN_TIMEOUT_SECONDS": "10",
  "APISIX_SNIS": ""
}
EOF

: > "$tmp/empty.env"
if ! (
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
  while IFS= read -r name; do
    unset "$name"
  done << EOF
$(jq -r 'keys[]' "$tmp/expected-env.json")
EOF
  docker compose --env-file "$tmp/empty.env" \
    -f "$root/docker-compose.yml" config --format json \
    > "$tmp/rendered.json"
); then
  fail "docker compose config failed"
fi

assert_jq 'services are not the one-Node etcd, APISIX, Certwarden set' \
  '.services | keys == ["apisix", "certwarden", "etcd"]'

# The harness is a separate render with its own test-only services.
if ! (
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
  docker compose --env-file "$tmp/empty.env" \
    -f "$root/tests/e2e/compose.yml" config --format json \
    > "$tmp/harness.json"
); then
  fail "harness compose config failed"
fi
jq -e '.services | keys ==
  ["apisix", "certwarden", "challtestsrv", "etcd", "pebble"]' \
  "$tmp/harness.json" > /dev/null ||
  fail "harness compose is not separate from the Node template"

for service in etcd apisix certwarden; do
  assert_jq "$service does not use host networking" \
    --arg service "$service" \
    '.services[$service].network_mode == "host"'
done

for arg in \
  --listen-client-urls=http://127.0.0.1:2379 \
  --advertise-client-urls=http://127.0.0.1:2379 \
  --listen-peer-urls=http://127.0.0.1:2380 \
  --initial-advertise-peer-urls=http://127.0.0.1:2380 \
  --initial-cluster=default=http://127.0.0.1:2380
do
  assert_jq "etcd is missing $arg" \
    --arg arg "$arg" \
    '.services.etcd.command | index($arg) != null'
done
assert_jq 'etcd exposes a wildcard address' \
  '.services.etcd.command | all(.[]; contains("0.0.0.0") | not)'

assert_jq 'APISIX does not mount the inline config' \
  '.services.apisix.configs[] |
    select(.source == "apisix-config") |
    .target == "/usr/local/apisix/conf/config.yaml"'
jq -er '.configs["apisix-config"].content' \
  "$tmp/rendered.json" > "$tmp/apisix-config.yaml" ||
  fail "APISIX inline config is missing"
grep -Fq 'ip: 127.0.0.1' "$tmp/apisix-config.yaml" ||
  fail "APISIX Admin does not bind to loopback"
grep -Fq 'http://127.0.0.1:2379' "$tmp/apisix-config.yaml" ||
  fail "APISIX does not use loopback etcd"
grep -Fq '127.0.0.0/24' "$tmp/apisix-config.yaml" ||
  fail "APISIX Admin does not restrict clients to loopback"
grep -Fq 'key: ""' "$tmp/apisix-config.yaml" ||
  fail "APISIX Admin key is not an empty placeholder"
if grep -Fq '0.0.0.0' "$tmp/apisix-config.yaml"; then
  fail "APISIX config exposes a wildcard address"
fi

assert_jq 'Certwarden does not use this repository image' \
  --arg root "$root" \
  '.services.certwarden.build.context == $root
    and .services.certwarden.build.dockerfile == "Dockerfile"
    and .services.certwarden.image == "certwarden:node"'
assert_jq 'Certwarden does not use the image entrypoint' \
  '.services.certwarden.entrypoint | join(" ") ==
    "/usr/local/bin/certwarden"'
assert_jq 'Certwarden does not invoke the Cycle' \
  '.services.certwarden.command | join(" ") == "run-cycle"'

assert_jq 'Certwarden environment does not match the template contract' \
  --slurpfile expected "$tmp/expected-env.json" \
  '.services.certwarden.environment == $expected[0]'

if grep -Eiq 'pebble|challtestsrv|fake[_-]?admin|neilpang/acme\.sh' \
  "$tmp/rendered.json"; then
  fail "rendered template contains a test harness or upstream acme.sh image"
fi

printf '%s\n' "node template ok"
