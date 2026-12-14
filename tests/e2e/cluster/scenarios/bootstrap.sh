#!/bin/sh
# Shared entry for a #20 scenario script. The caller sets CW_SCENARIO_NAME,
# CW_SCENARIO_TIER, CW_SCENARIO_TIMEOUT, CW_SCENARIO_TIMING_SENSITIVE, and
# CW_SCENARIO_FLOW before sourcing this file.
set -eu

CW_E2E_ROOT=$(CDPATH='' cd -- "$(dirname "$0")/../../../.." && pwd)
CW_E2E_DIR=$CW_E2E_ROOT/tests/e2e
CW_E2E_CLUSTER_DIR=$CW_E2E_DIR/cluster
CW_E2E_SCENARIO_DIR=$CW_E2E_CLUSTER_DIR/scenarios
export CW_E2E_ROOT CW_E2E_DIR CW_E2E_CLUSTER_DIR CW_E2E_SCENARIO_DIR

# shellcheck disable=SC1091
. "$CW_E2E_CLUSTER_DIR/harness.sh"
# shellcheck disable=SC1091
. "$CW_E2E_SCENARIO_DIR/lib.sh"
# shellcheck disable=SC1091
. "$CW_E2E_SCENARIO_DIR/flows.sh"

# shellcheck disable=SC2329 # invoked indirectly by the EXIT trap
_cw_scenario_exit_trap() {
  _cw_scenario_status=$?
  trap - EXIT INT TERM
  cw_scenario_emergency_cleanup "$CW_SCENARIO_NAME" || true
  cw_scenario_serial_unlock || true
  exit "$_cw_scenario_status"
}
trap _cw_scenario_exit_trap EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cw_scenario_require_run || exit 1
cw_scenario_serial_lock || exit 1
cw_scenario_begin \
  "$CW_SCENARIO_NAME" \
  "$CW_SCENARIO_TIER" \
  "$CW_SCENARIO_TIMEOUT" \
  "$CW_SCENARIO_TIMING_SENSITIVE"
_cw_scenario_main_rc=0
"$CW_SCENARIO_FLOW" || _cw_scenario_main_rc=$?
cw_scenario_finish "$_cw_scenario_main_rc" || true
exit "$_cw_scenario_main_rc"
