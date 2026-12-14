#!/bin/sh
# tier: nightly
# issue: 20
# timing-sensitive: false
# simulation: single-host-3-node-simulation
# A paused CA failure before the issued-copy write leaves the existing issued
# copy and SSL resource unchanged.
set -eu
CW_SCENARIO_NAME=pre-issued-failure
CW_SCENARIO_TIER=nightly
CW_SCENARIO_TIMEOUT=300
CW_SCENARIO_TIMING_SENSITIVE=false
CW_SCENARIO_FLOW=cw_scenario_pre_issued_failure
export CW_SCENARIO_NAME CW_SCENARIO_TIER CW_SCENARIO_TIMEOUT
export CW_SCENARIO_TIMING_SENSITIVE CW_SCENARIO_FLOW
_cw_scenario_bootstrap=$(dirname "$0")/bootstrap.sh

# shellcheck disable=SC1090,SC1091
. "$_cw_scenario_bootstrap"
