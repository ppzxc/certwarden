#!/bin/sh
# Aggregate Bats, single-Node, single-host cluster simulation, real 3-host,
# and Cloudflare/Let's Encrypt staging coverage from scenario metadata and
# per-run evidence. Unexecuted entries are always "unverified", never passed.
set -eu

CW_E2E_ROOT=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
CW_E2E_SCENARIO_DIR=$CW_E2E_ROOT/tests/e2e/cluster/scenarios
export CW_E2E_ROOT CW_E2E_SCENARIO_DIR

fail() {
  printf 'coverage: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat << 'EOF'
Usage: tests/e2e/coverage.sh [options]

Options:
  --evidence-root DIR    Evidence root (default: $CW_E2E_EVIDENCE_ROOT or
                         .e2e-evidence).
  --output-dir DIR       Report directory (default: EVIDENCE_ROOT/coverage).
  --single-run DIR       Explicit single-Node run directory.
  --cluster-run DIR      Explicit cluster run directory.
  --bats-result FILE     Bats result: "success"/"failure" or JSON .result.
  --single-result FILE   Single-node job result: "success"/"failure" or JSON .result.
  --cluster-result FILE  Cluster job result: "success"/"failure" or JSON .result.
  --nightly-result FILE  Generator result: "success"/"failure" or JSON .result.
  --bats-coverage FILE   Per-scenario Bats ownership map
                         (default: tests/e2e/bats-coverage.json).
  --require-executed SCOPES
                         Comma-separated required execution scopes:
                         bats, single-node, cluster-pr, cluster-nightly,
                         cluster-manual. Reports are always written before a
                         strict non-zero exit. Blocked external tiers are
                         rejected.
  --tier NAME            Workflow tier (default: nightly).
  --timeout-seconds N    Workflow timeout recorded in the report.
  --duration-seconds N   Workflow duration recorded in the report.
  --started-at ISO       Workflow start time.
  --finished-at ISO      Workflow finish time.
  -h, --help             Show this help.

Scenario metadata inputs:
  - issue #18 PR registration: scenarios/pr-registration.json
  - issue #14 domain expansion: scenarios/domain-expansion.tier.json
  - issue #19 per-scenario *.tier.json
  - issue #20 metadata.json plus per-scenario *.tier.json
  - issue #21 per-scenario *.meta
  - issue #23 per-scenario *.tier.json
EOF
}

evidence_root=${CW_E2E_EVIDENCE_ROOT:-$CW_E2E_ROOT/.e2e-evidence}
output_dir=
single_run=
cluster_run=
bats_result_file=
single_result_file=
cluster_result_file=
nightly_result_file=
bats_coverage_file=$CW_E2E_ROOT/tests/e2e/bats-coverage.json
required_executed=
require_executed_set=false
workflow_tier=nightly
timeout_seconds=0
duration_seconds=0
started_at=
finished_at=

while [ "$#" -gt 0 ]; do
  case $1 in
    --evidence-root)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      evidence_root=$2
      shift 2
      ;;
    --output-dir)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      output_dir=$2
      shift 2
      ;;
    --single-run)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      single_run=$2
      shift 2
      ;;
    --cluster-run)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      cluster_run=$2
      shift 2
      ;;
    --bats-result)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      bats_result_file=$2
      shift 2
      ;;
    --single-result)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      single_result_file=$2
      shift 2
      ;;
    --cluster-result)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      cluster_result_file=$2
      shift 2
      ;;
    --nightly-result)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      nightly_result_file=$2
      shift 2
      ;;
    --bats-coverage)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      bats_coverage_file=$2
      shift 2
      ;;
    --require-executed)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      if [ "$require_executed_set" = true ]; then
        required_executed=$required_executed,$2
      else
        required_executed=$2
        require_executed_set=true
      fi
      shift 2
      ;;
    --tier)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      workflow_tier=$2
      shift 2
      ;;
    --timeout-seconds)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      timeout_seconds=$2
      shift 2
      ;;
    --duration-seconds)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      duration_seconds=$2
      shift 2
      ;;
    --started-at)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      started_at=$2
      shift 2
      ;;
    --finished-at)
      [ "$#" -ge 2 ] || fail "$1 requires a value"
      finished_at=$2
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      fail "unknown option $1"
      ;;
  esac
done

case $timeout_seconds in
  '' | *[!0-9]*) fail "--timeout-seconds must be a non-negative integer" ;;
esac
case $duration_seconds in
  '' | *[!0-9]*) fail "--duration-seconds must be a non-negative integer" ;;
esac

if [ "$require_executed_set" = true ]; then
  [ -n "$required_executed" ] ||
    fail "--require-executed requires a non-empty scope list"
  _cw_required_rest=$required_executed
  _cw_required_normalized=
  _cw_required_done=false
  while [ "$_cw_required_done" = false ]; do
    case $_cw_required_rest in
      *,*)
        _cw_required_scope=${_cw_required_rest%%,*}
        _cw_required_rest=${_cw_required_rest#*,}
        ;;
      *)
        _cw_required_scope=$_cw_required_rest
        _cw_required_rest=
        _cw_required_done=true
        ;;
    esac
    [ -n "$_cw_required_scope" ] ||
      fail "--require-executed contains an empty scope"
    case $_cw_required_scope in
      bats | single-node | cluster-pr | cluster-nightly | cluster-manual) ;;
      real-3-host | real_3_host | real3host | cloudflare-le-staging | cloudflare_le_staging | cloudflare | lets-encrypt | let-s-encrypt | cloudflare-lets-encrypt-staging)
        fail "--require-executed cannot require blocked external tier: $_cw_required_scope"
        ;;
      *)
        fail "--require-executed unknown scope: $_cw_required_scope"
        ;;
    esac
    case ",$_cw_required_normalized," in
      *",$_cw_required_scope,"*) ;;
      *)
        if [ -n "$_cw_required_normalized" ]; then
          _cw_required_normalized=$_cw_required_normalized,$_cw_required_scope
        else
          _cw_required_normalized=$_cw_required_scope
        fi
        ;;
    esac
  done
  required_executed=$_cw_required_normalized
fi

[ -n "$output_dir" ] || output_dir=$evidence_root/coverage
mkdir -p "$output_dir"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM

if [ -n "$required_executed" ]; then
  printf '%s\n' "$required_executed" |
    jq -R 'split(",")' > "$tmp/required-scopes.json"
else
  printf '[]\n' > "$tmp/required-scopes.json"
fi

[ -f "$bats_coverage_file" ] ||
  fail "missing Bats coverage map: $bats_coverage_file"
jq -e '
  .schema == 1
  and (.layers | type == "object")
  and all(.layers[];
    type == "object"
    and all(.[]; type == "array" and all(.[]; type == "string")))
' "$bats_coverage_file" > /dev/null ||
  fail "invalid Bats coverage map: $bats_coverage_file"
jq -c '.layers' "$bats_coverage_file" > "$tmp/bats-map.json"

cw_coverage_resolve_run() {
  _cw_resolve_root=$1
  _cw_resolve_pointer=$2
  _cw_resolve_explicit=$3
  if [ -n "$_cw_resolve_explicit" ]; then
    [ -d "$_cw_resolve_explicit" ] || return 1
    printf '%s\n' "$_cw_resolve_explicit"
    return 0
  fi
  [ -f "$_cw_resolve_root/$_cw_resolve_pointer" ] || return 0
  _cw_resolve_path=$(cat "$_cw_resolve_root/$_cw_resolve_pointer" \
    2> /dev/null || true)
  if [ -n "$_cw_resolve_path" ] && [ -d "$_cw_resolve_path" ]; then
    printf '%s\n' "$_cw_resolve_path"
  elif [ -n "$_cw_resolve_path" ] &&
    [ -d "$_cw_resolve_root/$(basename "$_cw_resolve_path")" ]; then
    printf '%s\n' "$_cw_resolve_root/$(basename "$_cw_resolve_path")"
  fi
}

# Result, evidence path, duration, and timeout for one registered scenario.
cw_coverage_scenario_result() {
  _cw_result_run=$1
  _cw_result_name=$2
  _cw_result=unverified
  _cw_result_evidence=
  _cw_result_duration=
  _cw_result_timeout=
  if [ -n "$_cw_result_run" ]; then
    _cw_result_file=
    if [ -f "$_cw_result_run/scenarios/$_cw_result_name/result.json" ]; then
      # Some scenarios (contention, keep, renewal) write a scenario-specific
      # result without a top-level result/rc. Fall back to the feature file.
      _cw_result_candidate=$(jq -r '
        if (.result // "") != "" then .result
        elif (.rc // null) != null then
          (if .rc == 0 then "success" else "failure" end)
        else "" end
      ' "$_cw_result_run/scenarios/$_cw_result_name/result.json" \
        2> /dev/null || true)
      if [ -n "$_cw_result_candidate" ]; then
        _cw_result_file=$_cw_result_run/scenarios/$_cw_result_name/result.json
        _cw_result_evidence=scenarios/$_cw_result_name/result.json
      fi
    fi
    if [ -z "$_cw_result_file" ] &&
      [ -f "$_cw_result_run/features/$_cw_result_name.json" ]; then
      _cw_result_file=$_cw_result_run/features/$_cw_result_name.json
      _cw_result_evidence=features/$_cw_result_name.json
    fi
    if [ -n "$_cw_result_file" ]; then
      _cw_result_raw=$(jq -r '
        if (.result // "") != "" then .result
        elif (.rc // null) != null then
          (if .rc == 0 then "success" else "failure" end)
        else "unknown" end
      ' "$_cw_result_file" 2> /dev/null || printf 'unknown')
      case $_cw_result_raw in
        success | passed) _cw_result=passed ;;
        failure | failed) _cw_result=failed ;;
        *) _cw_result=unverified ;;
      esac
      _cw_result_duration=$(jq -r '.duration_seconds // empty' \
        "$_cw_result_file" 2> /dev/null || true)
      _cw_result_timeout=$(jq -r '.timeout_seconds // empty' \
        "$_cw_result_file" 2> /dev/null || true)
      if [ -f "$_cw_result_run/features/$_cw_result_name.json" ]; then
        if [ -z "$_cw_result_duration" ]; then
          _cw_result_duration=$(jq -r '.duration_seconds // empty' \
            "$_cw_result_run/features/$_cw_result_name.json" \
            2> /dev/null || true)
        fi
        if [ -z "$_cw_result_timeout" ]; then
          _cw_result_timeout=$(jq -r '.timeout_seconds // empty' \
            "$_cw_result_run/features/$_cw_result_name.json" \
            2> /dev/null || true)
        fi
      fi
    fi
  fi
  printf '%s\t%s\t%s\t%s\n' \
    "$_cw_result" \
    "$_cw_result_evidence" \
    "$_cw_result_duration" \
    "$_cw_result_timeout"
}

cw_coverage_security() {
  _cw_security_run=$1
  if [ -z "$_cw_security_run" ]; then
    printf '1\tmissing\n'
    return 0
  fi
  _cw_security_scan_rc=missing
  if [ -f "$_cw_security_run/security/private-key-scan.rc" ]; then
    _cw_security_scan_rc=$(cat \
      "$_cw_security_run/security/private-key-scan.rc" 2> /dev/null ||
      printf 'missing')
  fi
  _cw_security_txt_rc=1
  _cw_security_txt_status=missing
  if [ -f "$_cw_security_run/security/private-key-scan.txt" ]; then
    _cw_security_txt_status=$(head -n 1 \
      "$_cw_security_run/security/private-key-scan.txt" 2> /dev/null ||
      printf 'missing')
    [ "$_cw_security_txt_status" = "private key scan: clean" ] &&
      _cw_security_txt_rc=0
  fi
  _cw_security_manifest_rc=missing
  _cw_security_manifest_status=missing
  if [ -f "$_cw_security_run/manifest.json" ]; then
    _cw_security_manifest_rc=$(jq -r \
      'if .security.private_key_scan_rc == null then "missing"
       else (.security.private_key_scan_rc | tostring) end' \
      "$_cw_security_run/manifest.json" 2> /dev/null || printf 'invalid')
    _cw_security_manifest_status=$(jq -r \
      '.security.private_key_scan // "missing"' \
      "$_cw_security_run/manifest.json" 2> /dev/null || printf 'invalid')
  fi
  _cw_security_rc=0
  [ "$_cw_security_scan_rc" = 0 ] || _cw_security_rc=1
  [ "$_cw_security_txt_rc" -eq 0 ] || _cw_security_rc=1
  [ "$_cw_security_manifest_rc" = 0 ] || _cw_security_rc=1
  [ "$_cw_security_manifest_status" = "private key scan: clean" ] ||
    _cw_security_rc=1
  if [ "$_cw_security_rc" -eq 0 ]; then
    _cw_security_status="private key scan: clean"
  elif [ "$_cw_security_txt_status" = "private key scan: removed" ] ||
    [ "$_cw_security_manifest_status" = "private key scan: removed" ]; then
    _cw_security_status="private key scan: removed"
  elif [ "$_cw_security_scan_rc" = missing ] ||
    [ "$_cw_security_txt_status" = missing ] ||
    [ "$_cw_security_manifest_rc" = missing ] ||
    [ "$_cw_security_manifest_status" = missing ]; then
    _cw_security_status=missing
  elif [ "$_cw_security_txt_rc" -eq 1 ]; then
    _cw_security_status=$_cw_security_txt_status
  else
    _cw_security_status=invalid
  fi
  printf '%s\t%s\n' "$_cw_security_rc" "$_cw_security_status"
}

cw_coverage_run_completion() {
  _cw_completion_run=$1
  if [ -z "$_cw_completion_run" ]; then
    printf 'unverified\t\tfalse\n'
    return 0
  fi
  _cw_completion_result=missing
  _cw_completion_exit=
  _cw_completion_command=missing
  if [ -f "$_cw_completion_run/manifest.json" ]; then
    _cw_completion_result=$(jq -r '.result // "unknown"' \
      "$_cw_completion_run/manifest.json" 2> /dev/null || printf 'invalid')
    _cw_completion_exit=$(jq -r \
      'if .exit_code == null then "" else (.exit_code | tostring) end' \
      "$_cw_completion_run/manifest.json" 2> /dev/null || true)
    _cw_completion_command=$(jq -r '.command // "missing"' \
      "$_cw_completion_run/manifest.json" 2> /dev/null || printf 'invalid')
  fi
  _cw_completion_final=false
  case $_cw_completion_command in
    all | nightly | restart-matrix | down)
      _cw_completion_final=true
      ;;
  esac
  _cw_completion_ok=false
  if [ "$_cw_completion_result" = success ] &&
    [ "$_cw_completion_exit" = 0 ] &&
    [ "$_cw_completion_final" = true ]; then
    _cw_completion_ok=true
  fi
  printf '%s\t%s\t%s\n' "$_cw_completion_result" \
    "$_cw_completion_exit" "$_cw_completion_ok"
}

cw_coverage_result_file() {
  _cw_rf_file=$1
  _cw_rf_value=unknown
  _cw_rf_rc=
  [ -f "$_cw_rf_file" ] || fail "missing result file: $_cw_rf_file"
  if jq -e . "$_cw_rf_file" > /dev/null 2>&1; then
    _cw_rf_raw=$(jq -r '
      if (.result // "") != "" then .result
      elif (.rc // null) == 0 then "success"
      elif (.rc // null) != null then "failure"
      else "unknown" end
    ' "$_cw_rf_file" 2> /dev/null || printf 'unknown')
    _cw_rf_rc=$(jq -r '.rc // empty' "$_cw_rf_file" 2> /dev/null || true)
  else
    _cw_rf_raw=$(tr -d '[:space:]' < "$_cw_rf_file")
  fi
  case $_cw_rf_raw in
    success | passed) _cw_rf_value=success ;;
    failure | failed) _cw_rf_value=failure ;;
  esac
  printf '%s\t%s\n' "$_cw_rf_value" "$_cw_rf_rc"
}

if [ -n "$single_run" ] && [ ! -d "$single_run" ]; then
  fail "--single-run directory does not exist: $single_run"
fi
if [ -n "$cluster_run" ] && [ ! -d "$cluster_run" ]; then
  fail "--cluster-run directory does not exist: $cluster_run"
fi
single_run=$(cw_coverage_resolve_run \
  "$evidence_root" current "$single_run")
cluster_run=$(cw_coverage_resolve_run \
  "$evidence_root" cluster-current "$cluster_run")
single_security=$(cw_coverage_security "$single_run")
cluster_security=$(cw_coverage_security "$cluster_run")
single_security_rc=$(printf '%s' "$single_security" | cut -f1)
single_security_status=$(printf '%s' "$single_security" | cut -f2)
cluster_security_rc=$(printf '%s' "$cluster_security" | cut -f1)
cluster_security_status=$(printf '%s' "$cluster_security" | cut -f2)
single_completion=$(cw_coverage_run_completion "$single_run")
cluster_completion=$(cw_coverage_run_completion "$cluster_run")
single_manifest_result=$(printf '%s' "$single_completion" | cut -f1)
single_manifest_exit=$(printf '%s' "$single_completion" | cut -f2)
single_complete=$(printf '%s' "$single_completion" | cut -f3)
cluster_manifest_result=$(printf '%s' "$cluster_completion" | cut -f1)
cluster_manifest_exit=$(printf '%s' "$cluster_completion" | cut -f2)
cluster_complete=$(printf '%s' "$cluster_completion" | cut -f3)

single_result_present=false
single_result=not-run
single_result_rc=
single_result_evidence=
if [ -n "$single_result_file" ]; then
  single_result_present=true
  single_result_evidence=$single_result_file
  _cw_single_result_line=$(cw_coverage_result_file "$single_result_file")
  single_result=$(printf '%s' "$_cw_single_result_line" | cut -f1)
  single_result_rc=$(printf '%s' "$_cw_single_result_line" | cut -f2)
fi
cluster_result_present=false
cluster_result=not-run
cluster_result_rc=
cluster_result_evidence=
if [ -n "$cluster_result_file" ]; then
  cluster_result_present=true
  cluster_result_evidence=$cluster_result_file
  _cw_cluster_result_line=$(cw_coverage_result_file "$cluster_result_file")
  cluster_result=$(printf '%s' "$_cw_cluster_result_line" | cut -f1)
  cluster_result_rc=$(printf '%s' "$_cw_cluster_result_line" | cut -f2)
fi
nightly_result_present=false
nightly_result=not-run
nightly_result_rc=
nightly_result_evidence=
if [ -n "$nightly_result_file" ]; then
  nightly_result_present=true
  nightly_result_evidence=$nightly_result_file
  _cw_nightly_result_line=$(cw_coverage_result_file "$nightly_result_file")
  nightly_result=$(printf '%s' "$_cw_nightly_result_line" | cut -f1)
  nightly_result_rc=$(printf '%s' "$_cw_nightly_result_line" | cut -f2)
fi

# Merge metadata sources. Later non-empty values win, so #20 metadata
# timeouts survive alongside #20 per-scenario tier entrypoints.
: > "$tmp/raw.jsonl"
if [ -f "$CW_E2E_SCENARIO_DIR/metadata.json" ]; then
  jq -c '.scenarios[] | {
    name: .name,
    issue: 20,
    tier: .tier,
    manual: (.tier == "manual"),
    entrypoint: ("sh tests/e2e/cluster/run.sh scenario " + .name),
    timeout_seconds: .timeout_seconds,
    expected_seconds: .expected_seconds,
    timing_sensitive: .timing_sensitive,
    description: .description,
    source: "metadata"
  }' "$CW_E2E_SCENARIO_DIR/metadata.json" >> "$tmp/raw.jsonl"
fi
for _cw_tier_file in "$CW_E2E_SCENARIO_DIR"/*.tier.json; do
  [ -f "$_cw_tier_file" ] || continue
  jq -c '{
    name: .scenario,
    issue: .issue,
    tier: .tier,
    manual: .manual,
    entrypoint: (.entrypoints[0] // ""),
    topology: .topology,
    simulation: .simulation,
    description: (.description // ""),
    source: "tier"
  }
  + (if .timeout_seconds then {timeout_seconds: .timeout_seconds} else {} end)
  + (if .expected_seconds then {expected_seconds: .expected_seconds} else {} end)
  + (if .scenarios then {members: .scenarios} else {} end)' \
    "$_cw_tier_file" >> "$tmp/raw.jsonl"
done
for _cw_meta_file in "$CW_E2E_SCENARIO_DIR"/*.meta; do
  [ -f "$_cw_meta_file" ] || continue
  _cw_meta_name=
  _cw_meta_tier=
  _cw_meta_manual=
  _cw_meta_drive=
  _cw_meta_topology=
  _cw_meta_description=
  while IFS='=' read -r _cw_meta_key _cw_meta_value; do
    case $_cw_meta_key in
      name) _cw_meta_name=$_cw_meta_value ;;
      tier) _cw_meta_tier=$_cw_meta_value ;;
      manual) _cw_meta_manual=$_cw_meta_value ;;
      drive) _cw_meta_drive=$_cw_meta_value ;;
      topology) _cw_meta_topology=$_cw_meta_value ;;
      description) _cw_meta_description=$_cw_meta_value ;;
    esac
  done < "$_cw_meta_file"
  [ -n "$_cw_meta_name" ] || continue
  jq -n \
    --arg name "$_cw_meta_name" \
    --arg tier "$_cw_meta_tier" \
    --arg manual "$_cw_meta_manual" \
    --arg drive "$_cw_meta_drive" \
    --arg topology "$_cw_meta_topology" \
    --arg description "$_cw_meta_description" \
    '{name: $name, issue: 21, tier: $tier,
      manual: ($manual == "true"),
      entrypoint: ("sh tests/e2e/cluster/run.sh drive " + $drive),
      topology: $topology, simulation: true,
      description: $description, source: "meta"}' \
    >> "$tmp/raw.jsonl"
done
if [ -f "$CW_E2E_SCENARIO_DIR/pr-registration.json" ]; then
  jq -c '. as $registration | .scenarios[] | {
    name: .name,
    issue: (.issue // $registration.issue),
    tier: $registration.tier,
    manual: true,
    entrypoint: $registration.entrypoint,
    drive: .drive,
    topology: $registration.topology,
    simulation: $registration.simulation,
    description: .description,
    source: "pr-registration"
  }' "$CW_E2E_SCENARIO_DIR/pr-registration.json" >> "$tmp/raw.jsonl"
fi

jq -s '
  [group_by(.name)[]
    | map(with_entries(select(.value != null and .value != "")))
    | add]
  | sort_by(.issue, .name)
' "$tmp/raw.jsonl" > "$tmp/merged.json"

: > "$tmp/cluster-scenarios.jsonl"
jq -c '.[]' "$tmp/merged.json" | while IFS= read -r _cw_scenario; do
  _cw_name=$(printf '%s' "$_cw_scenario" | jq -r '.name')
  _cw_result_line=$(cw_coverage_scenario_result "$cluster_run" "$_cw_name")
  _cw_result=$(printf '%s' "$_cw_result_line" | cut -f1)
  _cw_evidence=$(printf '%s' "$_cw_result_line" | cut -f2)
  _cw_duration=$(printf '%s' "$_cw_result_line" | cut -f3)
  _cw_timeout=$(printf '%s' "$_cw_result_line" | cut -f4)
  _cw_duration_json=null
  _cw_timeout_json=null
  case $_cw_duration in
    '' | *[!0-9]*) ;;
    *) _cw_duration_json=$_cw_duration ;;
  esac
  case $_cw_timeout in
    '' | *[!0-9]*) ;;
    *) _cw_timeout_json=$_cw_timeout ;;
  esac
  printf '%s' "$_cw_scenario" | jq -c \
    --slurpfile bats "$tmp/bats-map.json" \
    --arg layer single-host-cluster-simulation \
    --arg result "$_cw_result" \
    --arg evidence "$_cw_evidence" \
    --argjson result_duration "$_cw_duration_json" \
    --argjson result_timeout "$_cw_timeout_json" \
    '($bats[0]["single-host-cluster-simulation"][.name] // []) as $bats_files |
    . + {
      bats: $bats_files,
      layer: $layer,
      result: $result,
      evidence: $evidence,
      duration_seconds: (.duration_seconds // $result_duration),
      timeout_seconds: (.timeout_seconds // $result_timeout)
    }' >> "$tmp/cluster-scenarios.jsonl"
done
jq -s '.' "$tmp/cluster-scenarios.jsonl" > "$tmp/cluster-scenarios.json"

: > "$tmp/single-scenarios.jsonl"
while IFS='|' read -r _cw_single_name _cw_single_issue \
  _cw_single_description
do
  [ -n "$_cw_single_name" ] || continue
  _cw_single_line=$(cw_coverage_scenario_result \
    "$single_run" "$_cw_single_name")
  _cw_single_result=$(printf '%s' "$_cw_single_line" | cut -f1)
  _cw_single_evidence=$(printf '%s' "$_cw_single_line" | cut -f2)
  _cw_single_duration=$(printf '%s' "$_cw_single_line" | cut -f3)
  _cw_single_timeout=$(printf '%s' "$_cw_single_line" | cut -f4)
  _cw_single_duration_json=null
  _cw_single_timeout_json=null
  case $_cw_single_duration in
    '' | *[!0-9]*) ;;
    *) _cw_single_duration_json=$_cw_single_duration ;;
  esac
  case $_cw_single_timeout in
    '' | *[!0-9]*) ;;
    *) _cw_single_timeout_json=$_cw_single_timeout ;;
  esac
  jq -n \
    --slurpfile bats "$tmp/bats-map.json" \
    --arg name "$_cw_single_name" \
    --argjson issue "$_cw_single_issue" \
    --arg description "$_cw_single_description" \
    --arg result "$_cw_single_result" \
    --arg evidence "$_cw_single_evidence" \
    --argjson duration "$_cw_single_duration_json" \
    --argjson timeout "$_cw_single_timeout_json" \
    '($bats[0]["single-node"][$name] // []) as $bats_files |
    {name: $name, issue: $issue, tier: "pr", manual: true,
      bats: $bats_files,
      layer: "single-node",
      entrypoint: ("sh tests/e2e/run.sh drive " + $name),
      description: $description, result: $result,
      evidence: $evidence, duration_seconds: $duration,
      timeout_seconds: $timeout}' >> "$tmp/single-scenarios.jsonl"
done << 'EOF'
issuance|15|Empty state becomes one Pebble-issued Certificate served for the whole Domain set.
domain-expansion|14|A one-domain Certificate is replaced by a two-domain Certificate and one SSL resource.
renewal|15|The next due Cycle replaces the serving Certificate and fingerprint.
keep|17|A non-due Cycle performs no ACME call and no SSL write.
recovery|15|Deploy-only recovery converges APISIX without ACME after a write failure.
restart-process|17|Process restart keeps containers, volumes, and state through a keep Cycle, then forced DNS-01 renewal replaces the Certificate.
recreate-preserve|17|Forced recreation changes container IDs but preserves volumes and state through a keep Cycle, then forced DNS-01 renewal replaces the Certificate.
reinit-volumes|17|Volume deletion starts empty and performs a fresh first issuance.
EOF
jq -s '.' "$tmp/single-scenarios.jsonl" > "$tmp/single-scenarios.json"

bats_executed=false
bats_result=unverified
bats_evidence=
if [ -n "$bats_result_file" ] && [ -f "$bats_result_file" ]; then
  bats_evidence=$bats_result_file
  if jq -e . "$bats_result_file" > /dev/null 2>&1; then
    _cw_bats_raw=$(jq -r '.result // empty' "$bats_result_file")
  else
    _cw_bats_raw=$(tr -d '[:space:]' < "$bats_result_file")
  fi
  case $_cw_bats_raw in
    success | passed)
      bats_executed=true
      bats_result=passed
      ;;
    failure | failed)
      bats_executed=true
      bats_result=failed
      ;;
  esac
fi

[ -n "$started_at" ] || started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
[ -n "$finished_at" ] || finished_at=$started_at

jq -n \
  --arg generated_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --arg tier "$workflow_tier" \
  --arg started_at "$started_at" \
  --arg finished_at "$finished_at" \
  --argjson timeout_seconds "$timeout_seconds" \
  --argjson duration_seconds "$duration_seconds" \
  --arg single_run "$single_run" \
  --arg cluster_run "$cluster_run" \
  --argjson bats_executed "$bats_executed" \
  --arg bats_result "$bats_result" \
  --arg bats_evidence "$bats_evidence" \
  --argjson single_security_rc "$single_security_rc" \
  --arg single_security_status "$single_security_status" \
  --argjson cluster_security_rc "$cluster_security_rc" \
  --arg cluster_security_status "$cluster_security_status" \
  --arg single_manifest_result "$single_manifest_result" \
  --arg single_manifest_exit "$single_manifest_exit" \
  --arg single_complete "$single_complete" \
  --arg cluster_manifest_result "$cluster_manifest_result" \
  --arg cluster_manifest_exit "$cluster_manifest_exit" \
  --arg cluster_complete "$cluster_complete" \
  --argjson single_result_present "$single_result_present" \
  --arg single_result "$single_result" \
  --arg single_result_rc "$single_result_rc" \
  --arg single_result_evidence "$single_result_evidence" \
  --argjson cluster_result_present "$cluster_result_present" \
  --arg cluster_result "$cluster_result" \
  --arg cluster_result_rc "$cluster_result_rc" \
  --arg cluster_result_evidence "$cluster_result_evidence" \
  --argjson nightly_present "$nightly_result_present" \
  --arg nightly_result "$nightly_result" \
  --arg nightly_result_rc "$nightly_result_rc" \
  --arg nightly_result_evidence "$nightly_result_evidence" \
  --slurpfile cluster "$tmp/cluster-scenarios.json" \
  --slurpfile single "$tmp/single-scenarios.json" \
  --slurpfile required_scopes "$tmp/required-scopes.json" \
  '
    def gate($result; $ok):
      if $ok then $result else "failed" end;
    def gate_scenarios($list; $ok):
      $list | map(. as $item | . + {
        asserted_result: .result,
        result: (
          if .result == "passed" and ($ok | not) then "failed"
          else .result end
        )
      });
    def summarize($list):
      {
        registered: ($list | length),
        executed: ([$list[] | select(.result != "unverified")] | length),
        passed: ([$list[] | select(.result == "passed")] | length),
        failed: ([$list[] | select(.result == "failed")] | length),
        unverified: ([$list[] | select(.result == "unverified")] | length),
        result: (
          if any($list[]; .result == "failed") then "failed"
          elif ($list | length) > 0
            and all($list[]; .result == "passed") then "passed"
          else "unverified"
          end
        )
      };
    def rc_value($value):
      if $value == "" then null
      else ($value | tonumber? // $value) end;
    def scope_status($required; $name; $ok):
      if ($required | index($name)) == null then "not-required"
      elif $ok then "passed"
      else "failed" end;
    def all_scope_passed($list):
      ($list | length) > 0 and all($list[]; .result == "passed");
    ($required_scopes[0] // []) as $required
    | ($cluster[0] // []) as $cluster_raw
    | ($single[0] // []) as $single_raw
    | (($single_run | length) == 0) as $single_absent
    | (($cluster_run | length) == 0) as $cluster_absent
    | ($single_result_present and $single_result != "success")
      as $single_job_bad
    | ($cluster_result_present and $cluster_result != "success")
      as $cluster_job_bad
    | ($nightly_present and $nightly_result != "success") as $nightly_bad
    | ($single_absent | not) as $single_present
    | ($cluster_absent | not) as $cluster_present
    | ($single_present
      and ($single_security_rc != 0 or $single_complete != "true"))
      as $single_evidence_bad
    | ($cluster_present
      and ($cluster_security_rc != 0 or $cluster_complete != "true"))
      as $cluster_evidence_bad
    | (($single_job_bad or $single_evidence_bad) | not) as $single_run_ok
    | (($cluster_job_bad or $nightly_bad or $cluster_evidence_bad) | not)
      as $cluster_run_ok
    | ($single_raw | gate_scenarios(.; $single_run_ok)) as $single_scenarios
    | ($cluster_raw | gate_scenarios(.; $cluster_run_ok)) as $cluster_scenarios
    | ($cluster_scenarios + $single_scenarios) as $all
    | ($single_run_ok and $cluster_run_ok) as $all_run_ok
    | {
        schema: 1,
        generated_at: $generated_at,
        workflow: {
          tier: $tier,
          started_at: $started_at,
          finished_at: $finished_at,
          duration_seconds: $duration_seconds,
          timeout_seconds: $timeout_seconds,
          single_node_result: {
            present: $single_result_present,
            result: $single_result,
            rc: rc_value($single_result_rc),
            evidence: (
              if $single_result_evidence == "" then null
              else $single_result_evidence end
            )
          },
          cluster_result: {
            present: $cluster_result_present,
            result: $cluster_result,
            rc: rc_value($cluster_result_rc),
            evidence: (
              if $cluster_result_evidence == "" then null
              else $cluster_result_evidence end
            )
          },
          nightly_result: {
            present: $nightly_present,
            result: $nightly_result,
            rc: rc_value($nightly_result_rc),
            evidence: (
              if $nightly_result_evidence == "" then null
              else $nightly_result_evidence end
            )
          }
        },
        runs: {
          single_node: {
            path: $single_run,
            present: (($single_run | length) > 0),
            manifest_result: $single_manifest_result,
            manifest_exit_code: (
              if $single_manifest_exit == "" then null
              else ($single_manifest_exit | tonumber? // $single_manifest_exit)
              end
            ),
            complete: ($single_complete == "true")
          },
          single_host_cluster_simulation: {
            path: $cluster_run,
            present: (($cluster_run | length) > 0),
            manifest_result: $cluster_manifest_result,
            manifest_exit_code: (
              if $cluster_manifest_exit == "" then null
              else ($cluster_manifest_exit | tonumber? // $cluster_manifest_exit)
              end
            ),
            complete: ($cluster_complete == "true")
          }
        },
        security: {
          single_node: {
            private_key_scan_rc: $single_security_rc,
            private_key_scan: $single_security_status
          },
          single_host_cluster_simulation: {
            private_key_scan_rc: $cluster_security_rc,
            private_key_scan: $cluster_security_status
          }
        },
        tiers: {
          bats: {
            name: "Bats (ACME-free branch/contract tests)",
            executed: $bats_executed,
            result: $bats_result,
            evidence: $bats_evidence
          },
          single_node: (({
            name: "Single Node",
            run: $single_run
          } + summarize($single_scenarios))
          | .result = gate(.result; $single_run_ok)),
          single_host_cluster_simulation: (({
            name: "Single-host cluster simulation",
            run: $cluster_run
          } + summarize($cluster_scenarios))
          | .result = gate(.result; $cluster_run_ok)),
          real_3_host: {
            name: "Real 3-host",
            executed: false,
            result: "unverified",
            reason: "blocked: no production cluster deployment definition; single-host simulation is not real three-host proof"
          },
          cloudflare_le_staging: {
            name: "Cloudflare / Let'\''s Encrypt staging",
            executed: false,
            result: "unverified",
            reason: "manual gate: requires Cloudflare credentials, public DNS, and Let'\''s Encrypt staging access"
          }
        },
        pr: (summarize([$all[] | select(.tier == "pr")])
          | .result = gate(.result; $all_run_ok)),
        nightly: (summarize([
          $all[] | select(.tier == "nightly" or .tier == "manual")
        ]) | .result = gate(.result; $all_run_ok)),
        execution: {
          required_executed: $required,
          scopes: {
            bats: scope_status($required; "bats";
              ($bats_result == "passed")
              and (($all | length) > 0)
              and all($all[]; ((.bats // []) | length) > 0)),
            "single-node": scope_status($required; "single-node";
              all_scope_passed([
                $all[] | select(.layer == "single-node")
              ])),
            "cluster-pr": scope_status($required; "cluster-pr";
              all_scope_passed([
                $all[]
                | select(.layer == "single-host-cluster-simulation"
                  and .tier == "pr")
              ])),
            "cluster-nightly": scope_status($required; "cluster-nightly";
              all_scope_passed([
                $all[]
                | select(.layer == "single-host-cluster-simulation"
                  and .tier == "nightly")
              ])),
            "cluster-manual": scope_status($required; "cluster-manual";
              all_scope_passed([
                $all[]
                | select(.layer == "single-host-cluster-simulation"
                  and .tier == "manual")
              ]))
          }
        },
        scenarios: $all
      }
  ' > "$tmp/coverage.json"

{
  printf '# E2E coverage report\n\n'
  printf 'Generated: %s\n\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf 'Workflow tier: **%s**  \n' "$workflow_tier"
  printf 'Duration: **%ss**  \n' "$duration_seconds"
  printf 'Timeout: **%ss**  \n' "$timeout_seconds"
  printf 'Single-Node run: %s  \n' "${single_run:-unexecuted}"
  printf 'Cluster run: %s\n\n' "${cluster_run:-unexecuted}"
  printf 'Unexecuted entries are **unverified**, never passed. '
  printf 'The single-host cluster simulation is not real three-host proof.\n\n'

  printf '## Tier summary\n\n'
  printf '| Tier | Executed | Result | Evidence / reason |\n'
  printf '| --- | --- | --- | --- |\n'
  jq -r '
    .tiers
    | "| Bats (ACME-free) | \(.bats.executed) | \(.bats.result) | \(.bats.evidence // "-") |",
      "| Single Node | \(.single_node.result != "unverified") | \(.single_node.result) | \(.single_node.run // "-") |",
      "| Single-host cluster simulation | \(.single_host_cluster_simulation.result != "unverified") | \(.single_host_cluster_simulation.result) | \(.single_host_cluster_simulation.run // "-") |",
      "| Real 3-host | false | unverified | \(.real_3_host.reason) |",
      "| Cloudflare / Let'\''s Encrypt staging | false | unverified | \(.cloudflare_le_staging.reason) |"
  ' "$tmp/coverage.json"
  jq -r '"Private-key scans: single Node **\(.security.single_node.private_key_scan)** (rc \(.security.single_node.private_key_scan_rc)), cluster **\(.security.single_host_cluster_simulation.private_key_scan)** (rc \(.security.single_host_cluster_simulation.private_key_scan_rc))."' \
    "$tmp/coverage.json"
  jq -r '"Run completion: single **\(.runs.single_node.manifest_result)** (complete \(.runs.single_node.complete), job \(.workflow.single_node_result.result)), cluster **\(.runs.single_host_cluster_simulation.manifest_result)** (complete \(.runs.single_host_cluster_simulation.complete), job \(.workflow.cluster_result.result)); nightly generator **\(.workflow.nightly_result.result)**."' \
    "$tmp/coverage.json"
  printf '\n'

  printf '## Required execution scopes\n\n'
  if [ -z "$required_executed" ]; then
    printf 'No required scopes (report-only).\n\n'
  else
    printf '| Scope | Result |\n'
    printf '| --- | --- |\n'
    jq -r '.execution as $execution
      | $execution.required_executed[] as $scope
      | "| \($scope) | \($execution.scopes[$scope]) |"' \
      "$tmp/coverage.json"
    printf '\n'
  fi

  printf '## PR tier scenarios\n\n'
  printf '| Scenario | Issue | Layer | Entry point | Result | Duration (s) | Timeout (s) | Evidence |\n'
  printf '| --- | --- | --- | --- | --- | --- | --- | --- |\n'
  jq -r '.scenarios[] | select(.tier == "pr") |
    "| \(.name) | \(.issue) | \(.layer) | \(.entrypoint) | \(.result) | \(.duration_seconds // "-") | \(.timeout_seconds // "-") | \(.evidence // "-") |"' "$tmp/coverage.json"
  printf '\n'

  printf '## Nightly / manual tier scenarios\n\n'
  printf '| Scenario | Issue | Tier | Entry point | Result | Duration (s) | Timeout (s) | Evidence |\n'
  printf '| --- | --- | --- | --- | --- | --- | --- | --- |\n'
  jq -r '.scenarios[] | select(.tier == "nightly" or .tier == "manual") |
    "| \(.name) | \(.issue) | \(.tier) | \(.entrypoint) | \(.result) | \(.duration_seconds // "-") | \(.timeout_seconds // "-") | \(.evidence // "-") |"' "$tmp/coverage.json"
  printf '\n'

  printf '## Coverage matrix\n\n'
  printf '| Scenario | Bats | Bats tests | Single Node | Single-host cluster simulation | Real 3-host | Cloudflare / LE staging |\n'
  printf '| --- | --- | --- | --- | --- | --- | --- |\n'
  jq -r '. as $root |
    $root.tiers.bats.result as $bats_suite |
    $root.scenarios[] |
    (if ((.bats // []) | length) > 0 then $bats_suite
      else "unverified" end) as $bats_result |
    (if ((.bats // []) | length) > 0 then (.bats | join(", "))
      else "-" end) as $bats_tests |
    "| \(.name) | \($bats_result) | \($bats_tests) | "
    + (if .layer == "single-node" then .result else "unverified" end)
    + " | "
    + (if .layer == "single-host-cluster-simulation" then .result else "unverified" end)
    + " | unverified | unverified |"' "$tmp/coverage.json"
  printf '\n'
} > "$tmp/coverage.md"

gate_rc=0
gate_message=
if jq -e '
  ([.tiers.bats.result, .tiers.single_node.result,
    .tiers.single_host_cluster_simulation.result,
    .pr.result, .nightly.result] | any(. == "failed"))
  or any(.scenarios[]; .result == "failed")
  or (.runs.single_node.present and (.runs.single_node.complete | not))
  or (.runs.single_host_cluster_simulation.present
    and (.runs.single_host_cluster_simulation.complete | not))
  or (.runs.single_node.present
    and .security.single_node.private_key_scan_rc != 0)
  or (.runs.single_host_cluster_simulation.present
    and .security.single_host_cluster_simulation.private_key_scan_rc != 0)
  or (.workflow.single_node_result.present
    and .workflow.single_node_result.result != "success")
  or (.workflow.cluster_result.present
    and .workflow.cluster_result.result != "success")
  or (.workflow.nightly_result.present
    and .workflow.nightly_result.result != "success")
' "$tmp/coverage.json" > /dev/null; then
  gate_rc=1
  gate_message='coverage: one or more tiers failed'
fi
if [ "$gate_rc" -eq 0 ] && [ -n "$required_executed" ] && jq -e '
  [.execution.scopes[]] | any(. == "failed")
' "$tmp/coverage.json" > /dev/null; then
  gate_rc=1
  gate_message='coverage: one or more required execution scopes failed'
fi

cat "$tmp/coverage.json" > "$output_dir/coverage.json"
cat "$tmp/coverage.md" > "$output_dir/coverage.md"
printf 'coverage report: %s\n' "$output_dir/coverage.json"
printf 'coverage summary: %s\n' "$output_dir/coverage.md"

if [ "$gate_rc" -ne 0 ]; then
  printf '%s\n' "$gate_message" >&2
  exit 1
fi
