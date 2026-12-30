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

# The pinned acme.sh talks to a stub ACME server that refuses the account.
# set -x shows which assertion failed.
if ! refused=$(
  docker run --rm -i --network none \
    -e CF_Token=dummy-cf-token \
    -e CERTWARDEN_APISIX_ADMIN_KEY=dummy-admin-key \
    -e CERTWARDEN_DOMAINS=example.com \
    -e CERTWARDEN_ACME_ACCOUNT_EMAIL=certwarden@example.test \
    -e CERTWARDEN_ACME_SERVER=http://127.0.0.1:14000/dir \
    -e CERTWARDEN_ACME_LOG_FILE=/var/lib/certwarden/acme/acme.log \
    certwarden:dev sh -s 2>&1 << 'EOF'
set -eu
cat > /tmp/stub << 'STUB'
#!/bin/sh
read -r method path _
length=0
while read -r name value && [ -n "${name%?}" ]; do
  [ "$name" != Content-Length: ] || length=$(printf '%s' "$value" | tr -cd 0-9)
done
head -c "$length" > /dev/null
status='429 Too Many Requests'
type=application/problem+json
body='{"type":"urn:ietf:params:acme:error:rateLimited","detail":"stub detail","status":429}'
if [ "$path" = /dir ]; then
  status='200 OK'
  type=application/json
  url=http://127.0.0.1:14000
  body="{\"newNonce\":\"$url/nonce\",\"newAccount\":\"$url/account\",\"newOrder\":\"$url/order\"}"
fi
printf '%s\r\n' "HTTP/1.1 $status" "Content-Type: $type" "Content-Length: ${#body}" \
  'Retry-After: 3600' 'Replay-Nonce: stub-nonce' 'Connection: close' ''
[ "$method" = HEAD ] || printf '%s' "$body"
STUB
chmod +x /tmp/stub
socat TCP-LISTEN:14000,bind=127.0.0.1,fork,reuseaddr EXEC:/tmp/stub &
curl -s --retry 50 --retry-delay 1 --retry-connrefused -o /dev/null "$CERTWARDEN_ACME_SERVER"

. /opt/certwarden/lib/common.sh
. /opt/certwarden/lib/acme.sh
rc=0
_cw_acme_issue > /tmp/output 2>&1 || rc=$?
cat /tmp/output
set -x
[ "$rc" -eq 2 ]
grep -qx 'acme.sh failed with exit code 1' /tmp/output
grep -qx 'last HTTP response: status 429, content-type application/problem+json, retry-after 3600' /tmp/output
[ "$(stat -c %a "$CERTWARDEN_ACME_LOG_FILE")" = 600 ]
grep -q 'stub detail' "$CERTWARDEN_ACME_LOG_FILE"
[ -z "$(grep -hE 'dummy-(cf-token|admin-key)' /tmp/output "$CERTWARDEN_ACME_LOG_FILE")" ]
[ -f /var/lib/certwarden/acme/account.conf ]
[ -z "$(grep -E '^LOG_(FILE|LEVEL)=' /var/lib/certwarden/acme/account.conf)" ]
EOF
); then
  fail "acme.sh failure diagnostics: $refused"
fi

printf '%s\n' "image pin ok"
