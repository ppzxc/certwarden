#!/bin/sh
# fingerprint.sh: extracted from common.sh.
# Sourced by common.sh; definitions only.

cw_scenario_serving_fingerprint() {
  _cw_scenario_fp_port=$1
  _cw_scenario_fp_sni=$2
  _cw_scenario_fp_tmp=$CW_E2E_TMP/scenario-serving-$_cw_scenario_fp_port.pem
  mkdir -p "$CW_E2E_TMP"
  if cw_cluster_serving_fingerprint \
    "$_cw_scenario_fp_port" "$_cw_scenario_fp_sni" "$_cw_scenario_fp_tmp"; then
    return 0
  fi
  printf '\n'
  return 0
}

cw_scenario_fingerprint_is() {
  _cw_scenario_is_port=$1
  _cw_scenario_is_sni=$2
  _cw_scenario_is_want=$3
  _cw_scenario_is_fp=$(cw_scenario_serving_fingerprint \
    "$_cw_scenario_is_port" "$_cw_scenario_is_sni")
  [ -n "$_cw_scenario_is_fp" ] && [ "$_cw_scenario_is_fp" = "$_cw_scenario_is_want" ]
}

cw_scenario_fingerprint_changed() {
  _cw_scenario_changed_port=$1
  _cw_scenario_changed_sni=$2
  _cw_scenario_changed_old=$3
  _cw_scenario_changed_fp=$(cw_scenario_serving_fingerprint \
    "$_cw_scenario_changed_port" "$_cw_scenario_changed_sni")
  [ -n "$_cw_scenario_changed_fp" ] &&
    [ "$_cw_scenario_changed_fp" != "$_cw_scenario_changed_old" ]
}

cw_scenario_wait_fingerprint() {
  _cw_scenario_wait_fp_node=$1
  _cw_scenario_wait_fp_port=$2
  _cw_scenario_wait_fp_sni=$3
  _cw_scenario_wait_fp_want=$4
  cw_wait_for "APISIX $_cw_scenario_wait_fp_node serves $_cw_scenario_wait_fp_want" \
    cw_scenario_fingerprint_is \
    "$_cw_scenario_wait_fp_port" \
    "$_cw_scenario_wait_fp_sni" \
    "$_cw_scenario_wait_fp_want"
}

cw_scenario_wait_fingerprint_change() {
  _cw_scenario_wait_change_node=$1
  _cw_scenario_wait_change_port=$2
  _cw_scenario_wait_change_sni=$3
  _cw_scenario_wait_change_old=$4
  cw_wait_for "APISIX $_cw_scenario_wait_change_node replaces $_cw_scenario_wait_change_old" \
    cw_scenario_fingerprint_changed \
    "$_cw_scenario_wait_change_port" \
    "$_cw_scenario_wait_change_sni" \
    "$_cw_scenario_wait_change_old"
}

cw_scenario_serving_set_first() {
  _cw_scenario_set_sni=$1
  shift
  _cw_scenario_set_first=
  for _cw_scenario_set_port in "$@"; do
    _cw_scenario_set_fp=$(cw_scenario_serving_fingerprint \
      "$_cw_scenario_set_port" "$_cw_scenario_set_sni")
    [ -n "$_cw_scenario_set_fp" ] || return 1
    if [ -z "$_cw_scenario_set_first" ]; then
      _cw_scenario_set_first=$_cw_scenario_set_fp
    else
      [ "$_cw_scenario_set_fp" = "$_cw_scenario_set_first" ] || return 1
    fi
  done
  [ -n "$_cw_scenario_set_first" ] || return 1
  printf '%s\n' "$_cw_scenario_set_first"
}

cw_scenario_serving_set_converged() {
  _cw_scenario_set_sni=$1
  _cw_scenario_set_want=$2
  shift 2
  _cw_scenario_set_first=$(cw_scenario_serving_set_first \
    "$_cw_scenario_set_sni" "$@") || return 1
  [ "$_cw_scenario_set_first" = "$_cw_scenario_set_want" ]
}

cw_scenario_serving_set_changed() {
  _cw_scenario_set_sni=$1
  _cw_scenario_set_old=$2
  shift 2
  _cw_scenario_set_first=$(cw_scenario_serving_set_first \
    "$_cw_scenario_set_sni" "$@") || return 1
  [ "$_cw_scenario_set_first" != "$_cw_scenario_set_old" ]
}

cw_scenario_wait_converged_ports() {
  _cw_scenario_wait_set_name=$1
  _cw_scenario_wait_set_phase=$2
  _cw_scenario_wait_set_sni=$3
  _cw_scenario_wait_set_want=$4
  shift 4
  cw_wait_for "APISIX set converges for $_cw_scenario_wait_set_name/$_cw_scenario_wait_set_phase" \
    cw_scenario_serving_set_converged \
    "$_cw_scenario_wait_set_sni" \
    "$_cw_scenario_wait_set_want" \
    "$@"
}

cw_scenario_wait_changed_ports() {
  _cw_scenario_wait_set_name=$1
  _cw_scenario_wait_set_phase=$2
  _cw_scenario_wait_set_sni=$3
  _cw_scenario_wait_set_old=$4
  shift 4
  cw_wait_for "APISIX set replaces $_cw_scenario_wait_set_old for $_cw_scenario_wait_set_name/$_cw_scenario_wait_set_phase" \
    cw_scenario_serving_set_changed \
    "$_cw_scenario_wait_set_sni" \
    "$_cw_scenario_wait_set_old" \
    "$@"
}

cw_scenario_converged_fingerprint() {
  _cw_scenario_converged_sni=$1
  shift
  _cw_scenario_converged_first=
  for _cw_scenario_converged_port in "$@"; do
    _cw_scenario_converged_fp=$(cw_scenario_serving_fingerprint \
      "$_cw_scenario_converged_port" "$_cw_scenario_converged_sni")
    [ -n "$_cw_scenario_converged_fp" ] || return 1
    if [ -z "$_cw_scenario_converged_first" ]; then
      _cw_scenario_converged_first=$_cw_scenario_converged_fp
    else
      [ "$_cw_scenario_converged_fp" = \
        "$_cw_scenario_converged_first" ] || return 1
    fi
  done
  [ -n "$_cw_scenario_converged_first" ] || return 1
  printf '%s\n' "$_cw_scenario_converged_first"
}

cw_scenario_wait_converged() {
  _cw_scenario_wait_converged_name=$1
  _cw_scenario_wait_converged_phase=$2
  _cw_scenario_wait_converged_sni=$3
  shift 3
  cw_wait_for "all APISIX converge for $_cw_scenario_wait_converged_name/$_cw_scenario_wait_converged_phase" \
    cw_scenario_converged_fingerprint \
    "$_cw_scenario_wait_converged_sni" \
    "$@"
}

cw_cluster_scenario_fingerprint_of() {
  jq -er '
    [.fingerprints[].sha256] | unique
    | if length == 1 and .[0] != "" then .[0]
      else error("serving fingerprints are not converged") end
  ' "$1/fingerprints.json"
}

cw_cluster_scenario_assert_snapshot_converged() {
  jq -e '
    (.fingerprints | length) == 3
    and (all(.fingerprints[];
      .present == true and ((.sha256 | length) > 0)))
    and (([.fingerprints[].sha256] | unique | length) == 1)
  ' "$1/fingerprints.json" > /dev/null || {
    cw_fail "APISIX serving Certificates did not converge"
    return 1
  }
}

cw_cluster_scenario_assert_snapshot_no_old() {
  jq -e --arg old "$2" \
    'all(.fingerprints[]; .sha256 != $old)' \
    "$1/fingerprints.json" > /dev/null || {
      cw_fail "an APISIX serving endpoint still has the old Certificate"
      return 1
    }
}

cw_cluster_wait_fingerprint_change() {
  _cw_wait_fp_old=$1
  _cw_wait_fp_sni=$2
  _cw_wait_fp_limit=${CW_E2E_CONVERGE_LIMIT:-90}
  _cw_wait_fp_i=0
  mkdir -p "$CW_E2E_TMP"
  while :; do
    _cw_wait_fp_first=
    _cw_wait_fp_ok=1
    for _cw_wait_fp_spec in \
      "1:$CW_E2E_APISIX1_SSL_PORT" \
      "2:$CW_E2E_APISIX2_SSL_PORT" \
      "3:$CW_E2E_APISIX3_SSL_PORT"
    do
      _cw_wait_fp_node=${_cw_wait_fp_spec%%:*}
      _cw_wait_fp_port=${_cw_wait_fp_spec#*:}
      _cw_wait_fp_pem=$CW_E2E_TMP/wait-fingerprint-$_cw_wait_fp_node.pem
      if _cw_wait_fp=$(cw_cluster_serving_fingerprint \
        "$_cw_wait_fp_port" "$_cw_wait_fp_sni" "$_cw_wait_fp_pem") &&
        [ -n "$_cw_wait_fp" ] &&
        [ "$_cw_wait_fp" != "$_cw_wait_fp_old" ]; then
        if [ -z "$_cw_wait_fp_first" ]; then
          _cw_wait_fp_first=$_cw_wait_fp
        elif [ "$_cw_wait_fp" != "$_cw_wait_fp_first" ]; then
          _cw_wait_fp_ok=0
          break
        fi
      else
        _cw_wait_fp_ok=0
        break
      fi
    done
    [ "$_cw_wait_fp_ok" -eq 1 ] && return 0
    _cw_wait_fp_i=$((_cw_wait_fp_i + 1))
    if [ "$_cw_wait_fp_i" -gt "$_cw_wait_fp_limit" ]; then
      cw_fail "APISIX serving Certificates did not converge to a new fingerprint"
      return 1
    fi
    sleep 1
  done
}
