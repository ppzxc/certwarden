#!/bin/sh
# The only seam is the rendered one-Node template; no service is started.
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

: > "$tmp/empty.env"
if ! (
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
  unset DOMAINS CF_Token ACME_ACCOUNT_EMAIL ACME_SERVER ACME_DNS_HOOK
  unset ACME_DNS_SLEEP CA_BUNDLE RENEW_THRESHOLD_DAYS ETCD_ENDPOINTS
  unset ETCD_LOCK_KEY APISIX_ADMIN_URL APISIX_ADMIN_KEY
  unset APISIX_ADMIN_TIMEOUT_SECONDS APISIX_SNIS LOCK_BACKEND DEPLOY_TARGET
  unset AUTO_UPGRADE
  docker compose --env-file "$tmp/empty.env" \
    -f "$root/docker-compose.yml" config --format json \
    > "$tmp/rendered.json"
); then
  fail "docker compose config failed"
fi

jq -e '.services | keys == ["apisix", "certwarden", "etcd"]' \
  "$tmp/rendered.json" > /dev/null ||
  fail "services are not the one-Node etcd, APISIX, Certwarden set"

for service in etcd apisix certwarden; do
  jq -e --arg service "$service" \
    '.services[$service].network_mode == "host"' \
    "$tmp/rendered.json" > /dev/null ||
    fail "$service does not use host networking"
done

for arg in \
  --listen-client-urls=http://127.0.0.1:2379 \
  --advertise-client-urls=http://127.0.0.1:2379 \
  --listen-peer-urls=http://127.0.0.1:2380 \
  --initial-advertise-peer-urls=http://127.0.0.1:2380 \
  --initial-cluster=default=http://127.0.0.1:2380
do
  jq -e --arg arg "$arg" \
    '.services.etcd.command | index($arg) != null' \
    "$tmp/rendered.json" > /dev/null ||
    fail "etcd is missing $arg"
done
jq -e '.services.etcd.command | all(.[]; contains("0.0.0.0") | not)' \
  "$tmp/rendered.json" > /dev/null ||
  fail "etcd exposes a wildcard address"

jq -e '.services.apisix.configs[] |
  select(.source == "apisix-config") |
  .target == "/usr/local/apisix/conf/config.yaml"' \
  "$tmp/rendered.json" > /dev/null ||
  fail "APISIX does not mount the inline config"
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

jq -e --arg root "$root" '
  .services.certwarden.build.context == $root
  and .services.certwarden.build.dockerfile == "Dockerfile"
  and .services.certwarden.image == "certwarden:node"
' "$tmp/rendered.json" > /dev/null ||
  fail "Certwarden does not use this repository image"
jq -e '.services.certwarden.entrypoint | join(" ") ==
  "/usr/local/bin/certwarden"' "$tmp/rendered.json" > /dev/null ||
  fail "Certwarden does not use the image entrypoint"
jq -e '.services.certwarden.command | join(" ") == "run-cycle"' \
  "$tmp/rendered.json" > /dev/null ||
  fail "Certwarden does not invoke the Cycle"

jq -e '
  .services.certwarden.environment as $env
  | $env.LOCK_BACKEND == "etcd"
  and $env.DEPLOY_TARGET == "apisix"
  and $env.AUTO_UPGRADE == "0"
  and $env.DOMAINS == ""
  and $env.ACME_ACCOUNT_EMAIL == ""
  and $env.ACME_SERVER == ""
  and $env.CF_Token == ""
  and $env.ACME_DNS_HOOK == "dns_cf"
  and $env.ACME_DNS_SLEEP == ""
  and $env.CA_BUNDLE == ""
  and $env.RENEW_THRESHOLD_DAYS == "30"
  and $env.ETCD_ENDPOINTS == "http://127.0.0.1:2379"
  and $env.ETCD_LOCK_KEY == "/locks/certwarden"
  and $env.APISIX_ADMIN_URL == "http://127.0.0.1:9180/apisix/admin/ssls/1"
  and $env.APISIX_ADMIN_KEY == ""
  and $env.APISIX_ADMIN_TIMEOUT_SECONDS == "10"
  and $env.APISIX_SNIS == ""
' "$tmp/rendered.json" > /dev/null ||
  fail "Certwarden environment does not match the template contract"

if grep -Eiq 'pebble|challtestsrv|fake[_-]?admin|neilpang/acme\.sh' \
  "$tmp/rendered.json"; then
  fail "rendered template contains a test harness or upstream acme.sh image"
fi

printf '%s\n' "node template ok"
