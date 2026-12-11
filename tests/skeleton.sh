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
command -v cw_lock_acquire > /dev/null || fail "cw_lock_acquire is not defined"
command -v cw_lock_release > /dev/null || fail "cw_lock_release is not defined"
command -v cw_deploy_get_expiry_epoch > /dev/null || fail "cw_deploy_get_expiry_epoch is not defined"
command -v cw_deploy_apply > /dev/null || fail "cw_deploy_apply is not defined"

bin/certwarden > /tmp/certwarden-usage.out 2> /tmp/certwarden-usage.err && fail "certwarden without args should fail" || status=$?
[ "$status" -eq 1 ] || fail "certwarden without args exited $status"
grep -q 'run-cycle' /tmp/certwarden-usage.err || fail "usage does not name run-cycle"

bin/certwarden run-cycle > /tmp/certwarden-cycle.out 2> /tmp/certwarden-cycle.err && fail "run-cycle should not succeed yet" || status=$?
[ "$status" -eq 1 ] || fail "run-cycle exited $status"

printf '%s\n' "skeleton ok"
