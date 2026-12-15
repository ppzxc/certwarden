#!/bin/sh
set -eu

CW_E2E_ROOT=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
CW_E2E_DIR=$CW_E2E_ROOT/tests/e2e
export CW_E2E_ROOT CW_E2E_DIR

# shellcheck disable=SC1091
. "$CW_E2E_DIR/harness.sh"

usage() {
  cat << 'EOF'
Usage: tests/e2e/run.sh [all|up|doctor|drive|collect|down]

Stages:
  up       Build and start this run's Compose project.
  doctor   Read-only build, ownership, port, auth, and readiness report.
  drive    Run named features without implicit teardown:
           issuance (first-issuance), renewal, recovery (deploy-recovery),
           keep, restart-process, recreate-preserve, reinit-volumes,
           domain-expansion, all.
  collect  Save serving Certificates, issued-copy metadata, lock, doctor,
           APISIX/etcd state, and a manifest under the run's evidence dir.
  down     Remove only this run's Compose resources; keep evidence.
  all      up, doctor, drive all, collect, down (default).

Environment:
  CW_E2E_RUN_ID          Name a new run directory for staged `up` (existing
                         non-empty directories are rejected for new attempts).
                         `all` runs `up --new` and uses an automatic new ID.
  CW_E2E_RUN_DIR         Use an explicit evidence directory for staged `up`;
                         `all` clears it and uses an automatic new directory.
  CW_E2E_EVIDENCE_ROOT   Evidence root (default: .e2e-evidence).
  CW_E2E_STATE_DIR       Run state directory (default: evidence root/state).
  CW_E2E_PROJECT         Compose project (default: per-run).
  CW_E2E_*_PORT          Host port overrides.
EOF
}

command=${1:-all}
if [ "$#" -gt 0 ]; then
  shift || true
fi

case $command in
  all) cw_cmd_all "$@" ;;
  up) cw_cmd_up "$@" ;;
  doctor) cw_cmd_doctor "$@" ;;
  drive) cw_cmd_drive "$@" ;;
  collect) cw_cmd_collect "$@" ;;
  down) cw_cmd_down "$@" ;;
  help | -h | --help)
    usage
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
