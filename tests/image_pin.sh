#!/bin/sh
# Stage 1 seam: the image installs the pinned acme.sh and etcdctl.
# Expected version strings come from the signed 3.1.8 tag and the etcd v3.7.4 release.
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

docker build -f docker/apisix/Dockerfile -t certwarden:dev .

version=$(docker run --rm certwarden:dev acme.sh --version)
printf '%s\n' "$version" | grep -q 'v3.1.8' || fail "acme.sh version is not v3.1.8: $version"

upgrade=$(docker run --rm certwarden:dev sh -c 'printf %s "$AUTO_UPGRADE"')
[ "$upgrade" = "0" ] || fail "AUTO_UPGRADE is '$upgrade'"

etcd_version=$(docker run --rm certwarden:dev etcdctl version)
printf '%s\n' "$etcd_version" | grep -q '3.7.4' || fail "etcdctl version is not 3.7.4: $etcd_version"

jq_version=$(docker run --rm certwarden:dev jq --version)
printf '%s\n' "$jq_version" | grep -q '^jq-' || fail "jq is not installed: $jq_version"

printf '%s\n' "image pin ok"
