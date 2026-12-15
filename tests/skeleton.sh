#!/bin/sh
# Stage 1 seam: libraries and plugins only define functions.
# Executing one directly succeeds and does not require etcd, Docker, or ACME.
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

for script in \
  lib/common.sh \
  lib/lock.sh \
  lib/acme.sh \
  plugins/lock/etcd.sh \
  plugins/deploy/apisix.sh
do
  [ -f "$script" ] || fail "missing $script"
  sh "$script" || fail "$script exited on direct execution"
done

# shellcheck disable=SC1091
. ./lib/common.sh
# shellcheck disable=SC1091
. ./lib/lock.sh
# shellcheck disable=SC1091
. ./lib/acme.sh
# shellcheck disable=SC1091
. ./plugins/lock/etcd.sh
# shellcheck disable=SC1091
. ./plugins/deploy/apisix.sh

command -v _cw_log > /dev/null || fail "_cw_log is not defined"
command -v _cw_lock_acquire > /dev/null || fail "_cw_lock_acquire is not defined"
command -v _cw_acme_issue > /dev/null || fail "_cw_acme_issue is not defined"
command -v _cw_acme_cleanup > /dev/null || fail "_cw_acme_cleanup is not defined"
command -v _cw_lock_fencing_token > /dev/null || fail "_cw_lock_fencing_token is not defined"
command -v cw_lock_fencing_token > /dev/null || fail "cw_lock_fencing_token is not defined"
command -v cw_deploy_before_write > /dev/null || fail "cw_deploy_before_write is not defined"
command -v cw_lock_acquire > /dev/null || fail "cw_lock_acquire is not defined"
command -v cw_lock_release > /dev/null || fail "cw_lock_release is not defined"
command -v cw_lock_hold > /dev/null || fail "cw_lock_hold is not defined"
command -v cw_deploy_get_expiry_epoch > /dev/null || fail "cw_deploy_get_expiry_epoch is not defined"
command -v cw_deploy_reconcile > /dev/null || fail "cw_deploy_reconcile is not defined"
command -v cw_deploy_publish > /dev/null || fail "cw_deploy_publish is not defined"
command -v cw_deploy_apply > /dev/null || fail "cw_deploy_apply is not defined"

bin/certwarden > /tmp/certwarden-usage.out 2> /tmp/certwarden-usage.err && fail "certwarden without args should fail" || status=$?
[ "$status" -eq 1 ] || fail "certwarden without args exited $status"
grep -q 'run-cycle' /tmp/certwarden-usage.err || fail "usage does not name run-cycle"

linkdir=$(mktemp -d)
ln -s "$root/bin/certwarden" "$linkdir/certwarden"
status=0
"$linkdir/certwarden" > /tmp/certwarden-link.out 2> /tmp/certwarden-link.err || status=$?
rm -rf "$linkdir"
[ "$status" -eq 1 ] || fail "symlinked certwarden without args exited $status"
grep -q 'usage: certwarden run-cycle' /tmp/certwarden-link.err ||
  fail "symlinked certwarden did not resolve CERTWARDEN_ROOT"

# Unset endpoints must fail before any etcdctl exec. A dial would miss this bound.
stubdir=$(mktemp -d)
sentinel=$stubdir/called
cat > "$stubdir/etcdctl" << EOF
#!/bin/sh
printf '%s\n' called > '$sentinel'
exit 99
EOF
chmod +x "$stubdir/etcdctl"
unset CERTWARDEN_ETCD_ENDPOINTS
status=0
PATH="$stubdir:$PATH" timeout 1 bin/certwarden run-cycle > /tmp/certwarden-cycle.out 2> /tmp/certwarden-cycle.err || status=$?
called=0
[ ! -e "$sentinel" ] || called=1
rm -rf "$stubdir"
[ "$status" -eq 2 ] || fail "run-cycle without endpoints exited $status"
[ "$called" -eq 0 ] || fail "run-cycle dialed etcdctl with endpoints unset"

printf '%s\n' "skeleton ok"
