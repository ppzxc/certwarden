#!/bin/sh
# tier: nightly
# issue: 20
# timing-sensitive: false
# simulation: single-host-3-node-simulation
# SIGKILL after lock acquisition leaves the lease/marker; another Node stays
# non-leader. The lease is inspected and revoked during cleanup, never waited
# out for 1200s.
set -eu
CW_SCENARIO_NAME=sigkill-lock-lease
CW_SCENARIO_TIER=nightly
CW_SCENARIO_TIMEOUT=180
CW_SCENARIO_TIMING_SENSITIVE=false
CW_SCENARIO_FLOW=cw_scenario_sigkill_lock_lease
export CW_SCENARIO_NAME CW_SCENARIO_TIER CW_SCENARIO_TIMEOUT
export CW_SCENARIO_TIMING_SENSITIVE CW_SCENARIO_FLOW
_cw_scenario_bootstrap=$(dirname "$0")/bootstrap.sh

# shellcheck disable=SC1090,SC1091
. "$_cw_scenario_bootstrap"
