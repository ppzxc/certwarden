#!/bin/sh
# tier: nightly
# issue: 20
# timing-sensitive: false
# simulation: single-host-3-node-simulation
# SIGTERM to an active Cycle exits 143, releases the lock, and another Node
# proceeds. External fault injection only; no product hooks.
set -eu
CW_SCENARIO_NAME=sigterm-active-cycle
CW_SCENARIO_TIER=nightly
CW_SCENARIO_TIMEOUT=180
CW_SCENARIO_TIMING_SENSITIVE=false
CW_SCENARIO_FLOW=cw_scenario_sigterm_active_cycle
export CW_SCENARIO_NAME CW_SCENARIO_TIER CW_SCENARIO_TIMEOUT
export CW_SCENARIO_TIMING_SENSITIVE CW_SCENARIO_FLOW
_cw_scenario_bootstrap=$(dirname "$0")/bootstrap.sh

# shellcheck disable=SC1090,SC1091
. "$_cw_scenario_bootstrap"
