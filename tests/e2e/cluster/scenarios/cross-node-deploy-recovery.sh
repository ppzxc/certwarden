#!/bin/sh
# tier: nightly
# issue: 20
# timing-sensitive: false
# simulation: single-host-3-node-simulation
# An external Admin proxy blocks PUT after the issued-copy write. The Cycle is
# terminated, Admin is restored, and a different Node performs deploy-only
# recovery with Pebble and challtestsrv stopped.
set -eu
CW_SCENARIO_NAME=cross-node-deploy-recovery
CW_SCENARIO_TIER=nightly
CW_SCENARIO_TIMEOUT=300
CW_SCENARIO_TIMING_SENSITIVE=false
CW_SCENARIO_FLOW=cw_scenario_cross_node_deploy_recovery
export CW_SCENARIO_NAME CW_SCENARIO_TIER CW_SCENARIO_TIMEOUT
export CW_SCENARIO_TIMING_SENSITIVE CW_SCENARIO_FLOW
_cw_scenario_bootstrap=$(dirname "$0")/bootstrap.sh

# shellcheck disable=SC1090,SC1091
. "$_cw_scenario_bootstrap"
