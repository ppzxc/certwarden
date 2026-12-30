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
  "CERTWARDEN_LOCK_BACKEND": "etcd",
  "CERTWARDEN_DEPLOY_TARGET": "apisix",
  "AUTO_UPGRADE": "0",
  "CERTWARDEN_DOMAINS": "",
  "CF_Token": "",
  "CERTWARDEN_ACME_ACCOUNT_EMAIL": "",
  "CERTWARDEN_ACME_SERVER": "",
  "CERTWARDEN_ACME_DNS_HOOK": "dns_cf",
  "CERTWARDEN_ACME_DNS_SLEEP": "",
  "CERTWARDEN_ACME_CA_BUNDLE": "",
  "CERTWARDEN_ACME_LOG_FILE": "",
  "CERTWARDEN_RENEW_THRESHOLD_DAYS": "30",
  "CERTWARDEN_ETCD_ENDPOINTS": "http://127.0.0.1:2379",
  "CERTWARDEN_ETCD_LOCK_KEY": "/locks/certwarden",
  "CERTWARDEN_APISIX_ADMIN_URL": "http://127.0.0.1:9180/apisix/admin/ssls/1",
  "CERTWARDEN_APISIX_ADMIN_KEY": "test-admin-key",
  "CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS": "10",
  "CERTWARDEN_APISIX_SNIS": ""
}
EOF

cat > "$tmp/expected-apisix-config.yaml" << 'EOF'
deployment:
  role: traditional
  role_traditional:
    config_provider: etcd
  etcd:
    host:
      - "http://127.0.0.1:2379"
    prefix: /apisix
  admin:
    admin_key_required: true
    admin_key:
      - name: admin
        key: "test-admin-key"
        role: admin
    allow_admin:
      - 127.0.0.0/24
    admin_listen:
      ip: 127.0.0.1
      port: 9180
apisix:
  node_listen: 9080
  enable_admin: true
  ssl:
    enable: true
    listen:
      - port: 9443
EOF

unset_template_env() {
  while IFS= read -r name; do
    unset "$name"
  done << EOF
$(jq -r 'keys[]' "$tmp/expected-env.json")
EOF
}

printf '%s\n' 'CERTWARDEN_APISIX_ADMIN_KEY=test-admin-key' > "$tmp/test.env"
: > "$tmp/empty.env"
if ! (
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
  unset_template_env
  docker compose --profile cycle --env-file "$tmp/test.env" \
    -f "$root/docker/apisix/docker-compose.yml" config --format json \
    > "$tmp/rendered.json"
); then
  fail "docker compose config failed"
fi

if (
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
  unset_template_env
  docker compose --profile cycle --env-file "$tmp/empty.env" \
    -f "$root/docker/apisix/docker-compose.yml" config --format json \
    > /dev/null 2>&1
); then
  fail "template renders with an empty CERTWARDEN_APISIX_ADMIN_KEY"
fi

default_services=$(
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
  unset_template_env
  docker compose --env-file "$tmp/test.env" \
    -f "$root/docker/apisix/docker-compose.yml" config --services
) || fail "default docker compose config failed"
if printf '%s\n' "$default_services" | grep -qx certwarden; then
  fail "one-shot Certwarden starts without the cycle profile"
fi

assert_jq 'services are not the one-Node etcd, APISIX, Certwarden set' \
  '.services | keys == ["apisix", "certwarden", "etcd"]'

for service in etcd apisix certwarden; do
  assert_jq "$service does not use host networking" \
    --arg service "$service" \
    '.services[$service].network_mode == "host"'
done

assert_jq 'etcd does not restart with the host' \
  '.services.etcd.restart == "unless-stopped"'
assert_jq 'APISIX does not restart with the host' \
  '.services.apisix.restart == "unless-stopped"'
assert_jq 'etcd healthcheck does not probe its loopback client endpoint' \
  '.services.etcd.healthcheck.test ==
    ["CMD", "etcdctl", "--endpoints=http://127.0.0.1:2379", "endpoint", "health"]'
assert_jq 'APISIX healthcheck does not probe its loopback Admin endpoint' \
  '.services.apisix.healthcheck.test ==
    ["CMD", "bash", "-c", "</dev/tcp/127.0.0.1/9180"]'
assert_jq 'APISIX does not wait for healthy etcd' \
  '.services.apisix.depends_on ==
    {"etcd": {"condition": "service_healthy", "required": true}}'

assert_jq 'etcd command does not match the loopback one-Node contract' \
  '.services.etcd.command == [
    "/usr/local/bin/etcd",
    "--name=default",
    "--data-dir=/var/lib/etcd",
    "--listen-client-urls=http://127.0.0.1:2379",
    "--advertise-client-urls=http://127.0.0.1:2379",
    "--listen-peer-urls=http://127.0.0.1:2380",
    "--initial-advertise-peer-urls=http://127.0.0.1:2380",
    "--initial-cluster=default=http://127.0.0.1:2380",
    "--initial-cluster-state=new",
    "--initial-cluster-token=certwarden-node"
  ]'

assert_jq 'APISIX does not mount the inline config' \
  '.services.apisix.configs[] |
    select(.source == "apisix-config") |
    .target == "/usr/local/apisix/conf/config.yaml"'
assert_jq 'APISIX inline config does not match the loopback contract' \
  --rawfile expected "$tmp/expected-apisix-config.yaml" \
  '.configs["apisix-config"].content == $expected'

assert_jq 'Certwarden does not use this repository image' \
  --arg root "$root" \
  '.services.certwarden.build.context == $root
    and .services.certwarden.build.dockerfile == "docker/apisix/Dockerfile"
    and .services.certwarden.image == "certwarden:node"'
assert_jq 'Certwarden does not use the image entrypoint' \
  '.services.certwarden.entrypoint | join(" ") ==
    "/usr/local/bin/certwarden"'
assert_jq 'Certwarden does not invoke the Cycle' \
  '.services.certwarden.command | join(" ") == "run-cycle"'
assert_jq 'Certwarden is not behind the one-shot cycle profile' \
  '.services.certwarden.profiles == ["cycle"]'
assert_jq 'Certwarden does not wait for healthy etcd and APISIX' \
  '.services.certwarden.depends_on == {
    "etcd": {"condition": "service_healthy", "required": true},
    "apisix": {"condition": "service_healthy", "required": true}
  }'

assert_jq 'Certwarden environment does not match the template contract' \
  --slurpfile expected "$tmp/expected-env.json" \
  '.services.certwarden.environment == $expected[0]'

example_keys=$(grep -E '^[A-Za-z_][A-Za-z0-9_]*=' \
  "$root/docker/apisix/certwarden.env.example" | cut -d= -f1 | sort)
rendered_keys=$(jq -r '.services.certwarden.environment | keys[]' \
  "$tmp/rendered.json" | sort)
[ "$rendered_keys" = "$example_keys" ] ||
  fail "Certwarden environment keys differ from docker/apisix/certwarden.env.example"

if grep -Eiq 'pebble|challtestsrv|fake[_-]?admin|neilpang/acme\.sh' \
  "$tmp/rendered.json"; then
  fail "rendered template contains a test harness or upstream acme.sh image"
fi

printf '%s\n' 'CERTWARDEN_APISIX_ADMIN_KEY=test-admin-key' \
  'CERTWARDEN_VERSION=1.2.3' > "$tmp/release.env"
if ! (
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
  unset_template_env
  unset CERTWARDEN_VERSION CERTWARDEN_IMAGE
  docker compose --profile cycle --env-file "$tmp/release.env" \
    -f "$root/docker/apisix/docker-compose.yml" \
    -f "$root/docker/apisix/docker-compose.release.yml" config --format json \
    > "$tmp/release.json"
); then
  fail "release compose override did not render"
fi

assert_release_jq() {
  _assert_release_jq_message=$1
  shift
  jq -e "$@" "$tmp/release.json" > /dev/null ||
    fail "$_assert_release_jq_message"
}

assert_release_jq 'release override must use the published GHCR image' \
  '.services.certwarden.image == "ghcr.io/ppzxc/certwarden:1.2.3"'
assert_release_jq 'release override must not build from source' \
  '.services.certwarden | has("build") | not'
assert_release_jq 'release override must keep the one-shot cycle profile' \
  '.services.certwarden.profiles == ["cycle"]'
assert_release_jq 'release override must keep the operational template services' \
  '.services | keys == ["apisix", "certwarden", "etcd"]'
assert_release_jq 'release override must keep host networking' '
  all(.services[]; .network_mode == "host")
'
assert_release_jq 'release override must keep the template environment' \
  --slurpfile expected "$tmp/expected-env.json" \
  '.services.certwarden.environment == $expected[0]'
if grep -Eiq 'pebble|challtestsrv|fake[_-]?admin' "$tmp/release.json"; then
  fail "release template contains test harness services or settings"
fi

if (
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
  unset_template_env
  unset CERTWARDEN_VERSION CERTWARDEN_IMAGE
  docker compose --profile cycle --env-file "$tmp/test.env" \
    -f "$root/docker/apisix/docker-compose.yml" \
    -f "$root/docker/apisix/docker-compose.release.yml" config --format json \
    > /dev/null 2>&1
); then
  fail "release override rendered without CERTWARDEN_VERSION"
fi

if ! (
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
  unset_template_env
  docker compose --profile cycle --env-file "$tmp/test.env" \
    -f "$root/docker/apisix/docker-compose.yml" \
    -f "$root/docker/apisix/docker-compose.bridge.yml" config --format json \
    > "$tmp/bridge.json"
); then
  fail "bridge override did not render"
fi

assert_bridge_jq() {
  _assert_bridge_jq_message=$1
  shift
  jq -e "$@" "$tmp/bridge.json" > /dev/null ||
    fail "$_assert_bridge_jq_message"
}

assert_bridge_jq 'bridge override must keep etcd, apisix, and certwarden services' \
  '.services | keys == ["apisix", "certwarden", "etcd"]'
assert_bridge_jq 'bridge override must keep host networking for etcd and certwarden' \
  '.services.etcd.network_mode == "host" and .services.certwarden.network_mode == "host"'
assert_bridge_jq 'bridge override etcd must listen for bridge-networked APISIX via host-gateway' \
  '.services.etcd.command | index("--listen-client-urls=http://0.0.0.0:2379") != null'
assert_bridge_jq 'bridge override must remove host networking from APISIX' \
  '.services.apisix | has("network_mode") | not'
assert_bridge_jq 'bridge override must attach APISIX to external frontend and backend networks' \
  '(.services.apisix.networks | keys | sort) == ["backend", "frontend"]
    and .networks.frontend.external == true
    and .networks.backend.external == true'
assert_bridge_jq 'bridge override must publish 80/443 and loopback-only Admin 9180' \
  '([.services.apisix.ports[] | {target, published, host_ip}] | sort_by(.target)) == [
    {"target": 9080, "published": "80", "host_ip": null},
    {"target": 9180, "published": "9180", "host_ip": "127.0.0.1"},
    {"target": 9443, "published": "443", "host_ip": null}
  ] or ([.services.apisix.ports[] | {target, published, host_ip}] | sort_by(.target)) == [
    {"target": 9080, "published": "80", "host_ip": ""},
    {"target": 9180, "published": "9180", "host_ip": "127.0.0.1"},
    {"target": 9443, "published": "443", "host_ip": ""}
  ]'
assert_bridge_jq 'bridge override must map host.docker.internal for APISIX to reach host etcd' \
  '.services.apisix.extra_hosts | if type == "object"
    then .["host.docker.internal"] == "host-gateway"
    else (index("host.docker.internal=host-gateway") != null
      or index("host.docker.internal:host-gateway") != null)
    end'
assert_bridge_jq 'bridge override APISIX config must reach etcd via host.docker.internal and require Admin key on container port 9180' \
  '(.services.apisix.configs[] | select(.target == "/usr/local/apisix/conf/config.yaml") | .source) as $src
    | .configs[$src].content
    | contains("http://host.docker.internal:2379")
      and contains("ip: 0.0.0.0")
      and contains("port: 9180")
      and contains("127.0.0.0/24")
      and contains("10.0.0.0/8")
      and contains("172.16.0.0/12")
      and contains("192.168.0.0/16")
      and contains("admin_key_required: true")'
assert_bridge_jq 'bridge override must keep Certwarden template environment' \
  --slurpfile expected "$tmp/expected-env.json" \
  '.services.certwarden.environment == $expected[0]'

if ! (
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
  unset_template_env
  unset CERTWARDEN_VERSION CERTWARDEN_IMAGE
  docker compose --profile cycle --env-file "$tmp/release.env" \
    -f "$root/docker/apisix/docker-compose.yml" \
    -f "$root/docker/apisix/docker-compose.bridge.yml" \
    -f "$root/docker/apisix/docker-compose.release.yml" config --format json \
    > "$tmp/bridge-release.json"
); then
  fail "bridge + release override did not render"
fi

jq -e '
  .services.certwarden.image == "ghcr.io/ppzxc/certwarden:1.2.3"
  and (.services.apisix | has("network_mode") | not)
  and .services.etcd.network_mode == "host"
' "$tmp/bridge-release.json" > /dev/null ||
  fail "bridge + release override did not preserve bridge APISIX and release image"

printf '%s\n' "node template ok"
