#!/bin/sh
set -eu

CW_E2E_ROOT=$(CDPATH='' cd -- "$(dirname "$0")/../../.." && pwd)
CW_E2E_DIR=$CW_E2E_ROOT/tests/e2e
CW_E2E_CLUSTER_DIR=$CW_E2E_DIR/cluster
export CW_E2E_ROOT CW_E2E_DIR CW_E2E_CLUSTER_DIR

# shellcheck disable=SC1091
. "$CW_E2E_CLUSTER_DIR/harness.sh"

usage() {
  cat << 'EOF'
Usage: tests/e2e/cluster/run.sh [all|up|doctor|drive|scenario|restart-matrix|nightly|collect|down]

Three-Node single-host Docker Compose simulation (not real 3-host proof).

Stages:
  up       Build once and start three etcd members, then three APISIXes.
  doctor   Read-only build, ownership, ports, Admin auth, etcd quorum,
           and all three APISIX readiness checks.
  drive    Run named features without implicit teardown:
           contention (concurrent-contention), keep (cluster-keep),
           issuance (first-issuance), contexts, renewal (cluster-renewal),
           propagation (three-apisix-propagation),
           etcd-one-member-down (PR-safe), etcd-quorum-loss,
           etcd-rolling-restart, etcd-quorum-nightly,
           apisix-failure, ca-dns-failure, failure-recovery,
           cluster-restart-process, cluster-recreate-preserve,
           cluster-reinit-volumes, cluster-restart-simultaneous,
           cluster-restart-ordered, restart-matrix, domain-expansion,
           multi-domain-ha, all.
           all includes the PR core plus the PR-safe one-member check;
           nightly/manual failure scenarios stay out of all.
  scenario Run issue #20 interruption/recovery scenarios by name, all,
           nightly (non-manual tiers), or manual (manual tiers only).
           Scenarios use external fault injection and keep evidence.
  restart-matrix
           up, doctor, drive the #23 restart matrix, collect, down.
  nightly  up, doctor, then #18 PR core, #19 failure-recovery,
           #20 non-manual scenarios (all scenarios when
           CW_E2E_NIGHTLY_INCLUDE_MANUAL=1), #21 etcd-quorum-nightly,
           #23 restart-matrix, domain-expansion, multi-domain-ha, collect, down.
  collect  Save per-Node Cycle logs, per-APISIX serving Certificates,
           issued-copy metadata, lock, etcd/APISIX state, and manifest.
  down     Remove only this run's Compose resources; keep evidence.
  all      up, doctor, drive all, collect, down (default).

Environment:
  CW_E2E_RUN_ID          Name a new run directory for staged `up` (existing
                         non-empty directories are rejected for new attempts).
                         `all`, `nightly`, and `restart-matrix` use `up --new`
                         and automatically generate a new ID.
  CW_E2E_RUN_DIR         Use an explicit evidence directory for staged `up`;
                         `all`, `nightly`, and `restart-matrix` clear it and
                         use an automatic new directory.
  CW_E2E_EVIDENCE_ROOT   Evidence root (default: .e2e-evidence).
  CW_E2E_STATE_DIR       Run state directory (default: evidence/cluster-state).
  CW_E2E_PROJECT         Compose project (default: per-run cluster project).
  CW_E2E_NIGHTLY_INCLUDE_MANUAL
                         Set to 1 to include the manual timing-sensitive
                         scenario in run.sh nightly (default: 0).
  CW_E2E_*_PORT          Host port overrides for every published port.

Scenario metadata for #20 (tier, timeout, timing sensitivity) is in
scenarios/metadata.json. All #20 scenarios are non-PR; post-APISIX-write is
manual because its kill window is timing-sensitive.

Nightly/manual scenarios (#19) are documented in scenarios/README.md and
carry per-scenario *.tier.json metadata for #23 aggregation.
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
  scenario) cw_cmd_scenario "$@" ;;
  restart-matrix) cw_cmd_restart_matrix "$@" ;;
  nightly) cw_cmd_nightly "$@" ;;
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
