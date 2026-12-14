#!/bin/sh
# tier: manual
# issue: 20
# timing-sensitive: true
# simulation: single-host-3-node-simulation
# A controlled Admin proxy holds the PUT response after APISIX applied it. The
# Cycle is killed before lock release; a different Node converges without
# duplicate issuance. Manual tier: timing-sensitive kill window.
set -eu
CW_SCENARIO_NAME=post-apisix-pre-lock-release
CW_SCENARIO_TIER=manual
CW_SCENARIO_TIMEOUT=240
CW_SCENARIO_TIMING_SENSITIVE=true
CW_SCENARIO_FLOW=cw_scenario_post_apisix_pre_lock_release
export CW_SCENARIO_NAME CW_SCENARIO_TIER CW_SCENARIO_TIMEOUT
export CW_SCENARIO_TIMING_SENSITIVE CW_SCENARIO_FLOW
_cw_scenario_bootstrap=$(dirname "$0")/bootstrap.sh

# shellcheck disable=SC1090,SC1091
. "$_cw_scenario_bootstrap"
