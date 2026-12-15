#!/bin/sh
# evidence.sh: extracted from harness.sh.
# Sourced by harness.sh; definitions only.

cw_sanitize_stream() {
  _cw_sanitize_marker=
  if [ -n "${CW_E2E_RUN_DIR:-}" ]; then
    mkdir -p "$CW_E2E_RUN_DIR/security"
    _cw_sanitize_marker=$CW_E2E_RUN_DIR/security/private-key-redactions.log
  fi
  awk -v marker="$_cw_sanitize_marker" \
    -v source="${CW_E2E_SANITIZE_LABEL:-stream}" '
    /-----BEGIN [A-Z ]*PRIVATE KEY-----/ {
      in_key = 1
      found = 1
      print "[redacted private key]"
      next
    }
    in_key {
      if (/-----END [A-Z ]*PRIVATE KEY-----/) {
        in_key = 0
      }
      next
    }
    { print }
    END {
      if (found && marker != "") {
        print source >> marker
        close(marker)
      }
    }
  '
}

# Sanitize stdin into an evidence file, recording any redaction before the
# caller can delete its raw temporary input.
cw_sanitize_to() {
  _cw_sanitize_to_label=$1
  _cw_sanitize_to_dest=$2
  mkdir -p "$(dirname "$_cw_sanitize_to_dest")" || return 1
  _cw_sanitize_to_tmp=$(mktemp \
    "$_cw_sanitize_to_dest.tmp.XXXXXX") || return 1
  _cw_sanitize_to_prev=${CW_E2E_SANITIZE_LABEL+x}
  _cw_sanitize_to_old=${CW_E2E_SANITIZE_LABEL-}
  CW_E2E_SANITIZE_LABEL=$_cw_sanitize_to_label
  export CW_E2E_SANITIZE_LABEL
  _cw_sanitize_to_rc=0
  cw_sanitize_stream > "$_cw_sanitize_to_tmp" || _cw_sanitize_to_rc=$?
  if [ "$_cw_sanitize_to_prev" = x ]; then
    CW_E2E_SANITIZE_LABEL=$_cw_sanitize_to_old
    export CW_E2E_SANITIZE_LABEL
  else
    unset CW_E2E_SANITIZE_LABEL
  fi
  if [ "$_cw_sanitize_to_rc" -eq 0 ]; then
    mv "$_cw_sanitize_to_tmp" "$_cw_sanitize_to_dest" ||
      _cw_sanitize_to_rc=$?
  fi
  if [ "$_cw_sanitize_to_rc" -ne 0 ]; then
    rm -f "$_cw_sanitize_to_tmp" "$_cw_sanitize_to_dest"
  fi
  return "$_cw_sanitize_to_rc"
}

# Run a command, capture its output outside the evidence tree, and append only
# sanitized output to the final log path. Modes are `overwrite` and `append`.
cw_run_logged() {
  _cw_run_logged_mode=$1
  _cw_run_logged_label=$2
  _cw_run_logged_dest=$3
  shift 3
  mkdir -p "$(dirname "$_cw_run_logged_dest")" || return 1
  _cw_run_logged_raw=$(mktemp \
    "${TMPDIR:-/tmp}/certwarden-e2e-raw-log.XXXXXX") || return 1
  _cw_run_logged_rc=0
  "$@" > "$_cw_run_logged_raw" 2>&1 || _cw_run_logged_rc=$?
  _cw_run_logged_san=$(mktemp \
    "${TMPDIR:-/tmp}/certwarden-e2e-san-log.XXXXXX") || {
      rm -f "$_cw_run_logged_raw"
      [ "$_cw_run_logged_rc" -ne 0 ] || _cw_run_logged_rc=1
      return "$_cw_run_logged_rc"
    }
  _cw_run_logged_keep_san=0
  if cw_sanitize_to "$_cw_run_logged_label" "$_cw_run_logged_san" \
    < "$_cw_run_logged_raw"; then
    if [ "$_cw_run_logged_mode" = append ]; then
      if ! cat "$_cw_run_logged_san" >> "$_cw_run_logged_dest"; then
        [ "$_cw_run_logged_rc" -ne 0 ] || _cw_run_logged_rc=1
        _cw_run_logged_keep_san=1
      fi
    else
      if ! mv "$_cw_run_logged_san" "$_cw_run_logged_dest"; then
        [ "$_cw_run_logged_rc" -ne 0 ] || _cw_run_logged_rc=1
        _cw_run_logged_keep_san=1
      fi
    fi
  else
    [ "$_cw_run_logged_rc" -ne 0 ] || _cw_run_logged_rc=1
  fi
  rm -f "$_cw_run_logged_raw"
  if [ "$_cw_run_logged_keep_san" = 1 ]; then
    cw_fail "could not publish sanitized log to $_cw_run_logged_dest; temporary retained at $_cw_run_logged_san"
  else
    rm -f "$_cw_run_logged_san"
  fi
  return "$_cw_run_logged_rc"
}

cw_record_cert() {
  _cw_cert_name=$1
  _cw_cert_pem=$2
  [ -s "$_cw_cert_pem" ] || return 1
  mkdir -p "$CW_E2E_RUN_DIR/certificates"
  cp "$_cw_cert_pem" "$CW_E2E_RUN_DIR/certificates/$_cw_cert_name.pem"
  _cw_cert_fp=$(cw_fingerprint "$_cw_cert_pem") || return 1
  printf '%s\n' "$_cw_cert_fp" \
    > "$CW_E2E_RUN_DIR/certificates/$_cw_cert_name.sha256"
  _cw_cert_subject=$(openssl x509 -in "$_cw_cert_pem" -noout \
    -subject -nameopt RFC2253 2> /dev/null | sed 's/^subject=//' || true)
  _cw_cert_issuer=$(openssl x509 -in "$_cw_cert_pem" -noout \
    -issuer -nameopt RFC2253 2> /dev/null | sed 's/^issuer=//' || true)
  _cw_cert_not_after=$(openssl x509 -in "$_cw_cert_pem" -noout \
    -enddate 2> /dev/null | sed 's/^notAfter=//' || true)
  jq -n \
    --arg name "$_cw_cert_name" \
    --arg sha256 "$_cw_cert_fp" \
    --arg subject "$_cw_cert_subject" \
    --arg issuer "$_cw_cert_issuer" \
    --arg not_after "$_cw_cert_not_after" \
    '{name: $name, sha256: $sha256, subject: $subject,
      issuer: $issuer, not_after: $not_after}' \
    > "$CW_E2E_RUN_DIR/certificates/$_cw_cert_name.json"
}

cw_record_issued() {
  _cw_issued_id=$1
  _cw_issued_json=$(cw_etcdctl get \
    "/certwarden/issued/$_cw_issued_id" --print-value-only 2> /dev/null) ||
    return 1
  [ -n "$_cw_issued_json" ] || return 1
  _cw_issued_chain=$(printf '%s' "$_cw_issued_json" |
    jq -r '.fullchain // empty')
  _cw_issued_fp=$(printf '%s' "$_cw_issued_chain" |
    openssl x509 -noout -fingerprint -sha256 2> /dev/null |
    sed 's/^.*=//' || true)
  _cw_issued_subject=$(printf '%s' "$_cw_issued_chain" |
    openssl x509 -noout -subject -nameopt RFC2253 2> /dev/null |
    sed 's/^subject=//' || true)
  _cw_issued_not_after=$(printf '%s' "$_cw_issued_chain" |
    openssl x509 -noout -enddate 2> /dev/null |
    sed 's/^notAfter=//' || true)
  _cw_issued_lease=$(cw_etcdctl get \
    "/certwarden/issued/$_cw_issued_id" --write-out=json 2> /dev/null |
    jq -r 'if (.kvs | length) == 1 then (.kvs[0].lease // 0) else 0 end' \
      2> /dev/null || printf '0')
  mkdir -p "$CW_E2E_RUN_DIR/issued"
  printf '%s' "$_cw_issued_json" | jq \
    --arg id "$_cw_issued_id" \
    --arg lease "${_cw_issued_lease:-0}" \
    --arg fp "$_cw_issued_fp" \
    --arg subject "$_cw_issued_subject" \
    --arg not_after "$_cw_issued_not_after" \
    '{
      id: $id,
      recorded_at: .recorded_at,
      key_bytes: ((.key // "") | length),
      fullchain_bytes: ((.fullchain // "") | length),
      fullchain_sha256: $fp,
      subject: $subject,
      not_after: $not_after,
      lease: ($lease | tonumber? // 0),
      has_private_key: (((.key // "") | length) > 0)
    }' > "$CW_E2E_RUN_DIR/issued/$_cw_issued_id.json"
}

cw_record_lock() {
  mkdir -p "$CW_E2E_RUN_DIR/locks"
  _cw_lock_value=$(cw_etcdctl get /locks/certwarden --print-value-only \
    2> /dev/null || true)
  if [ -z "$_cw_lock_value" ]; then
    jq -n '{state: "clear"}' > "$CW_E2E_RUN_DIR/locks/certwarden.json"
  else
    jq -n --arg marker "$_cw_lock_value" \
      '{state: "held", marker: $marker}' \
      > "$CW_E2E_RUN_DIR/locks/certwarden.json"
  fi
}

cw_record_apisix() {
  _cw_apisix_id=$1
  mkdir -p "$CW_E2E_RUN_DIR/apisix"
  if _cw_apisix_json=$(cw_admin_request "$CW_E2E_ADMIN_KEY" \
    "/apisix/admin/ssls/$_cw_apisix_id"); then
    _cw_apisix_cert=$(printf '%s' "$_cw_apisix_json" |
      jq -r '.value.cert // empty')
    _cw_apisix_fp=$(printf '%s' "$_cw_apisix_cert" |
      openssl x509 -noout -fingerprint -sha256 2> /dev/null |
      sed 's/^.*=//' || true)
    printf '%s' "$_cw_apisix_json" | jq \
      --arg id "$_cw_apisix_id" \
      --arg fp "$_cw_apisix_fp" \
      '{
        id: (.value.id // $id),
        snis: (.value.snis // (if .value.sni then [.value.sni] else [] end)),
        status: (.value.status // null),
        cert_sha256: $fp,
        has_private_key: (((.value.key // "") | length) > 0)
      }' > "$CW_E2E_RUN_DIR/apisix/ssl-$_cw_apisix_id.json"
  else
    jq -n --arg id "$_cw_apisix_id" \
      '{id: $id, present: false}' \
      > "$CW_E2E_RUN_DIR/apisix/ssl-$_cw_apisix_id.json"
  fi
}

cw_collect_logs() {
  mkdir -p "$CW_E2E_RUN_DIR/logs" "${CW_E2E_TMP:-${TMPDIR:-/tmp}}"
  _cw_logs_tmp=${CW_E2E_TMP:-${TMPDIR:-/tmp}}/compose-logs.txt
  _cw_logs_rc=0
  cw_compose logs --no-color > "$_cw_logs_tmp" 2>&1 || _cw_logs_rc=$?
  _cw_logs_sanitize_rc=0
  cw_sanitize_to logs/compose.log \
    "$CW_E2E_RUN_DIR/logs/compose.log" < "$_cw_logs_tmp" ||
    _cw_logs_sanitize_rc=$?
  rm -f "$_cw_logs_tmp"
  if [ "$_cw_logs_rc" -ne 0 ]; then
    return "$_cw_logs_rc"
  fi
  return "$_cw_logs_sanitize_rc"
}

cw_scrub_evidence() {
  [ -n "${CW_E2E_RUN_DIR:-}" ] && [ -d "$CW_E2E_RUN_DIR" ] || return 0
  mkdir -p "$CW_E2E_RUN_DIR/security"
  _cw_scrub_tmp=$CW_E2E_RUN_DIR/security/.private-key-scan.tmp
  _cw_scrub_rc_file=$CW_E2E_RUN_DIR/security/private-key-scan.rc
  _cw_scrub_redactions=$CW_E2E_RUN_DIR/security/private-key-redactions.log
  _cw_scrub_previous_rc=0
  if [ -f "$_cw_scrub_rc_file" ]; then
    _cw_scrub_previous_rc=$(cat "$_cw_scrub_rc_file" 2> /dev/null || printf '1')
  fi
  case $_cw_scrub_previous_rc in
    '' | *[!0-9]*) _cw_scrub_previous_rc=1 ;;
  esac
  : > "$_cw_scrub_tmp"
  find "$CW_E2E_RUN_DIR" -type f \
    ! -path '*/security/*' \
    ! -name 'manifest.json' ! -name 'manifest.json.tmp' \
    -print 2> /dev/null |
    while IFS= read -r _cw_scrub_file; do
      if grep -q -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' \
        "$_cw_scrub_file" 2> /dev/null; then
        rm -f "$_cw_scrub_file"
        printf 'removed %s\n' "${_cw_scrub_file#"$CW_E2E_RUN_DIR"/}" \
          >> "$_cw_scrub_tmp"
      fi
    done
  _cw_scrub_redaction_found=0
  if [ -s "$_cw_scrub_redactions" ]; then
    _cw_scrub_redaction_found=1
  fi
  _cw_scrub_found=0
  if [ -s "$_cw_scrub_tmp" ] || [ "$_cw_scrub_redaction_found" -eq 1 ]; then
    _cw_scrub_found=1
    {
      printf 'private key scan: removed\n'
      if [ "$_cw_scrub_redaction_found" -eq 1 ]; then
        sed 's/^/redacted /' "$_cw_scrub_redactions"
      fi
      cat "$_cw_scrub_tmp"
    } > "$CW_E2E_RUN_DIR/security/private-key-scan.txt"
  elif [ "$_cw_scrub_previous_rc" -eq 0 ]; then
    printf 'private key scan: clean\n' \
      > "$CW_E2E_RUN_DIR/security/private-key-scan.txt"
  fi
  if [ "$_cw_scrub_previous_rc" -ne 0 ]; then
    _cw_scrub_found=1
  fi
  printf '%s\n' "$_cw_scrub_found" > "$_cw_scrub_rc_file"
  rm -f "$_cw_scrub_tmp"
  [ "$_cw_scrub_found" -eq 0 ]
}

cw_security_gate() {
  _cw_security_gate_rc=${1:-0}
  case $_cw_security_gate_rc in
    '' | *[!0-9]*) _cw_security_gate_rc=1 ;;
  esac
  if [ -n "${CW_E2E_RUN_DIR:-}" ] &&
    [ -f "$CW_E2E_RUN_DIR/security/private-key-scan.rc" ]; then
    _cw_security_gate_scan_rc=$(cat \
      "$CW_E2E_RUN_DIR/security/private-key-scan.rc" 2> /dev/null || printf '1')
    case $_cw_security_gate_scan_rc in
      '' | *[!0-9]*) _cw_security_gate_scan_rc=1 ;;
    esac
    if [ "$_cw_security_gate_rc" -eq 0 ] &&
      [ "$_cw_security_gate_scan_rc" -ne 0 ]; then
      _cw_security_gate_rc=1
    fi
  fi
  return "$_cw_security_gate_rc"
}

cw_record_feature() {
  _cw_feature_name=$1
  _cw_feature_rc=$2
  _cw_feature_started=$3
  _cw_feature_timeout=${4:-${CW_E2E_FEATURE_TIMEOUT_SECONDS:-900}}
  _cw_feature_started_epoch=${5:-0}
  case $_cw_feature_timeout in
    '' | *[!0-9]*) _cw_feature_timeout=900 ;;
  esac
  case $_cw_feature_started_epoch in
    '' | *[!0-9]*) _cw_feature_started_epoch=0 ;;
  esac
  _cw_feature_duration=0
  if [ "$_cw_feature_started_epoch" -gt 0 ]; then
    _cw_feature_duration=$(($(date +%s) - _cw_feature_started_epoch))
  fi
  mkdir -p "$CW_E2E_RUN_DIR/features"
  jq -n --arg name "$_cw_feature_name" \
    --argjson rc "$_cw_feature_rc" \
    --arg started_at "$_cw_feature_started" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson duration_seconds "$_cw_feature_duration" \
    --argjson timeout_seconds "$_cw_feature_timeout" \
    '{name: $name, rc: $rc, result: (if $rc == 0 then "success" else "failure" end),
      started_at: $started_at, finished_at: $finished_at,
      duration_seconds: $duration_seconds,
      timeout_seconds: $timeout_seconds}' \
    > "$CW_E2E_RUN_DIR/features/$_cw_feature_name.json"
}

cw_manifest_write() {
  _cw_manifest_rc=${1:-0}
  _cw_manifest_command=${2:-unknown}
  [ -n "${CW_E2E_RUN_DIR:-}" ] || return 0
  if [ -f "$CW_E2E_RUN_DIR/state/env" ]; then
    _cw_manifest_state_gen=$(sed -n \
      "s/^CW_E2E_RUN_GENERATION='\\([^']*\\)'\$/\\1/p" \
      "$CW_E2E_RUN_DIR/state/env" 2> /dev/null | tail -n 1)
    if [ -n "$_cw_manifest_state_gen" ] &&
      [ "${CW_E2E_RUN_GENERATION:-}" != "$_cw_manifest_state_gen" ]; then
      cw_fail "refusing to write manifest for a run owned by another generation"
      return 1
    fi
  fi
  mkdir -p "$CW_E2E_RUN_DIR"
  _cw_manifest_security_rc=0
  cw_scrub_evidence || _cw_manifest_security_rc=$?
  _cw_manifest_effective_rc=$_cw_manifest_rc
  if [ "$_cw_manifest_effective_rc" -eq 0 ] &&
    [ "$_cw_manifest_security_rc" -ne 0 ]; then
    _cw_manifest_effective_rc=1
  fi
  _cw_manifest_security_status=unknown
  if [ -f "$CW_E2E_RUN_DIR/security/private-key-scan.txt" ]; then
    _cw_manifest_security_status=$(head -n 1 \
      "$CW_E2E_RUN_DIR/security/private-key-scan.txt" 2> /dev/null ||
      printf 'unknown')
  fi
  _cw_manifest_result=failure
  [ "$_cw_manifest_effective_rc" -eq 0 ] && _cw_manifest_result=success
  # Large evidence collections must not travel through argv: a full
  # nightly/manual matrix can exceed Linux's per-argument limit.
  _cw_manifest_tmp=$(mktemp -d \
    "${TMPDIR:-/tmp}/certwarden-manifest.XXXXXX") || return 1
  : > "$_cw_manifest_tmp/cycles.json"
  for _cw_manifest_rc_file in "$CW_E2E_RUN_DIR"/cycles/*.rc; do
    [ -f "$_cw_manifest_rc_file" ] || continue
    _cw_manifest_name=${_cw_manifest_rc_file##*/}
    _cw_manifest_name=${_cw_manifest_name%.rc}
    _cw_manifest_cycle_rc=$(cat "$_cw_manifest_rc_file")
    jq -n --arg name "$_cw_manifest_name" \
      --argjson rc "${_cw_manifest_cycle_rc:-0}" \
      '{name: $name, rc: $rc}' >> "$_cw_manifest_tmp/cycles.json"
  done
  : > "$_cw_manifest_tmp/certificates.json"
  for _cw_manifest_cert_file in "$CW_E2E_RUN_DIR"/certificates/*.json; do
    [ -f "$_cw_manifest_cert_file" ] || continue
    cat "$_cw_manifest_cert_file" >> "$_cw_manifest_tmp/certificates.json"
  done
  _cw_manifest_doctor_rc=null
  if [ -f "$CW_E2E_RUN_DIR/doctor/doctor.rc" ]; then
    _cw_manifest_doctor_rc=$(cat "$CW_E2E_RUN_DIR/doctor/doctor.rc")
  fi
  : > "$_cw_manifest_tmp/files.json"
  (
    cd "$CW_E2E_RUN_DIR" && find . -type f \
      ! -name manifest.json ! -name manifest.json.tmp \
      ! -path './state/tmp/*' | sort |
      while IFS= read -r _cw_manifest_file; do
        _cw_manifest_sum=$(sha256sum "$_cw_manifest_file" | awk '{print $1}')
        jq -n --arg path "${_cw_manifest_file#./}" \
          --arg sha256 "$_cw_manifest_sum" \
          '{path: $path, sha256: $sha256}'
      done
  ) >> "$_cw_manifest_tmp/files.json"
  _cw_manifest_ports=$(jq -n \
    --arg pebble "$CW_E2E_PEBBLE_PORT" \
    --arg pebble_mgmt "$CW_E2E_PEBBLE_MGMT_PORT" \
    --arg challtestsrv_dns "$CW_E2E_CHALLTESTSRV_DNS_PORT" \
    --arg challtestsrv_http "$CW_E2E_CHALLTESTSRV_HTTP_PORT" \
    --arg etcd "$CW_E2E_ETCD_PORT" \
    --arg apisix_admin "$CW_E2E_APISIX_ADMIN_PORT" \
    --arg apisix_ssl "$CW_E2E_APISIX_SSL_PORT" \
    '{pebble: $pebble, pebble_mgmt: $pebble_mgmt, challtestsrv_dns: $challtestsrv_dns, challtestsrv_http: $challtestsrv_http, etcd: $etcd, apisix_admin: $apisix_admin, apisix_ssl: $apisix_ssl}')
  _cw_manifest_extra={}
  if command -v cw_manifest_extra > /dev/null 2>&1; then
    _cw_manifest_extra=$(cw_manifest_extra 2> /dev/null) ||
      _cw_manifest_extra='{}'
  fi
  [ -n "$_cw_manifest_extra" ] || _cw_manifest_extra='{}'
  _cw_manifest_jq_rc=0
  jq -n \
    --arg topology "${CW_E2E_TOPOLOGY:-single-node-bridge}" \
    --argjson simulation "${CW_E2E_SIMULATION:-true}" \
    --argjson extra "$_cw_manifest_extra" \
    --arg run_id "${CW_E2E_RUN_ID:-}" \
    --arg project "${CW_E2E_PROJECT:-}" \
    --arg command "$_cw_manifest_command" \
    --arg result "$_cw_manifest_result" \
    --argjson exit_code "$_cw_manifest_effective_rc" \
    --arg created_at "${CW_E2E_CREATED_AT:-}" \
    --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson owned "${CW_E2E_OWNED:-0}" \
    --argjson security_rc "$_cw_manifest_security_rc" \
    --arg security_status "$_cw_manifest_security_status" \
    --slurpfile cycles "$_cw_manifest_tmp/cycles.json" \
    --slurpfile certificates "$_cw_manifest_tmp/certificates.json" \
    --argjson doctor_rc "$_cw_manifest_doctor_rc" \
    --slurpfile files "$_cw_manifest_tmp/files.json" \
    --argjson ports "$_cw_manifest_ports" \
    '{
      run_id: $run_id,
      project: $project,
      command: $command,
      result: $result,
      exit_code: $exit_code,
      created_at: $created_at,
      finished_at: $finished_at,
      owned: ($owned == 1),
      topology: $topology,
      simulation: $simulation,
      security: {
        private_key_scan_rc: $security_rc,
        private_key_scan: $security_status
      },
      ports: $ports,
      cycles: $cycles,
      certificates: $certificates,
      doctor: {rc: $doctor_rc},
      files: $files
    } + $extra' > "$CW_E2E_RUN_DIR/manifest.json.tmp" || _cw_manifest_jq_rc=$?
  rm -rf "$_cw_manifest_tmp"
  if [ "$_cw_manifest_jq_rc" -ne 0 ]; then
    rm -f "$CW_E2E_RUN_DIR/manifest.json.tmp"
    return "$_cw_manifest_jq_rc"
  fi
  if ! mv "$CW_E2E_RUN_DIR/manifest.json.tmp" \
    "$CW_E2E_RUN_DIR/manifest.json"; then
    rm -f "$CW_E2E_RUN_DIR/manifest.json.tmp"
    cw_fail "could not replace manifest.json"
    return 1
  fi
  return "$_cw_manifest_effective_rc"
}

cw_service_container_id() {
  cw_compose ps -q "$1" 2> /dev/null | sed '/^$/d' | head -n 1
}

cw_service_started_at() {
  _cw_started_id=$(cw_service_container_id "$1")
  [ -n "$_cw_started_id" ] || return 1
  docker inspect --format '{{.State.StartedAt}}' "$_cw_started_id" 2> /dev/null
}

cw_project_volumes() {
  _cw_project_volumes_out=$(docker volume ls \
    --filter "label=com.docker.compose.project=$CW_E2E_PROJECT" \
    --format '{{.Name}}' 2> /dev/null) || return 1
  printf '%s\n' "$_cw_project_volumes_out" | sed '/^$/d' | sort
}

cw_project_generations() {
  _cw_project_generations_containers=$(cw_project_containers) || return 1
  [ -n "$_cw_project_generations_containers" ] || return 0
  _cw_project_generations_ids=$(docker ps -aq \
    --filter "label=com.docker.compose.project=$CW_E2E_PROJECT" \
    2> /dev/null) || return 1
  [ -n "$_cw_project_generations_ids" ] || return 1
  _cw_project_generations_out=
  for _cw_project_generations_id in $_cw_project_generations_ids; do
    _cw_project_generations_value=$(docker inspect --format \
      '{{index .Config.Labels "certwarden.e2e.generation"}}' \
      "$_cw_project_generations_id" 2> /dev/null) || return 1
    [ -n "$_cw_project_generations_value" ] || return 1
    _cw_project_generations_out="${_cw_project_generations_out}${_cw_project_generations_value}
"
  done
  printf '%s' "$_cw_project_generations_out" | sed '/^$/d' | sort -u
}

cw_project_volume_generations() {
  _cw_project_volume_generations_names=$(cw_project_volumes) || return 1
  [ -n "$_cw_project_volume_generations_names" ] || return 0
  _cw_project_volume_generations_out=
  for _cw_volume_name in $_cw_project_volume_generations_names; do
    _cw_project_volume_generation_value=$(docker volume inspect --format \
      '{{index .Labels "certwarden.e2e.generation"}}' \
      "$_cw_volume_name" 2> /dev/null) || return 1
    [ -n "$_cw_project_volume_generation_value" ] || return 1
    _cw_project_volume_generations_out="${_cw_project_volume_generations_out}${_cw_project_volume_generation_value}
"
  done
  printf '%s' "$_cw_project_volume_generations_out" | sed '/^$/d' | sort -u
}

cw_assert_project_generation() {
  _cw_project_generation=${CW_E2E_RUN_GENERATION:-}
  [ -n "$_cw_project_generation" ] || return 0
  _cw_project_containers_now=$(cw_project_containers) || {
    cw_fail "could not inspect compose containers before down"
    return 1
  }
  _cw_project_volumes_now=$(cw_project_volumes) || {
    cw_fail "could not inspect compose volumes before down"
    return 1
  }
  if [ -z "$_cw_project_containers_now" ] &&
    [ -z "$_cw_project_volumes_now" ]; then
    return 0
  fi
  if [ -n "$_cw_project_containers_now" ]; then
    _cw_project_generations_now=$(cw_project_generations) || {
      cw_fail "could not verify container generations before down"
      return 1
    }
    if [ "$_cw_project_generations_now" != "$_cw_project_generation" ]; then
      cw_fail "refusing down: compose project $CW_E2E_PROJECT belongs to another run generation"
      return 1
    fi
  fi
  if [ -n "$_cw_project_volumes_now" ]; then
    _cw_project_volume_generations_now=$(cw_project_volume_generations) || {
      cw_fail "could not verify volume generations before down"
      return 1
    }
    if [ "$_cw_project_volume_generations_now" != "$_cw_project_generation" ]; then
      cw_fail "refusing down: compose volumes for $CW_E2E_PROJECT belong to another run generation"
      return 1
    fi
  fi
}

cw_run_metadata_owned() {
  [ -n "${CW_E2E_RUN_DIR:-}" ] &&
    [ -f "$CW_E2E_RUN_DIR/state/env" ] || return 1
  _cw_metadata_state_gen=$(cw_state_env_value \
    "$CW_E2E_RUN_DIR/state/env" CW_E2E_RUN_GENERATION)
  [ -n "$_cw_metadata_state_gen" ] &&
    [ "${CW_E2E_RUN_GENERATION:-}" = "$_cw_metadata_state_gen" ]
}

cw_down_missing_state_check() {
  _cw_missing_candidate=${1:-}
  if [ -n "${CW_E2E_RUN_ID:-}" ]; then
    _cw_missing_id=$CW_E2E_RUN_ID
  elif [ -n "$_cw_missing_candidate" ]; then
    _cw_missing_id=$(basename "$_cw_missing_candidate")
  else
    _cw_missing_id=
  fi
  if [ -n "${CW_E2E_PROJECT:-}" ]; then
    _cw_missing_project=$CW_E2E_PROJECT
  elif [ -n "$_cw_missing_id" ]; then
    _cw_missing_project=certwarden-e2e-$_cw_missing_id
  else
    cw_fail "cannot determine a compose project without run state"
    return 1
  fi
  _cw_missing_project=$(printf '%s' "$_cw_missing_project" |
    tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/-/g')
  if [ -n "$_cw_missing_candidate" ]; then
    CW_E2E_RUN_DIR=$_cw_missing_candidate
  elif [ -n "$_cw_missing_id" ]; then
    CW_E2E_RUN_DIR=$CW_E2E_EVIDENCE_ROOT/$_cw_missing_id
  fi
  CW_E2E_RUN_ID=$_cw_missing_id
  CW_E2E_PROJECT=$_cw_missing_project
  CW_E2E_RUN_GENERATION=
  CW_E2E_OWNED=0
  CW_E2E_STARTED=0
  export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT
  export CW_E2E_RUN_GENERATION CW_E2E_OWNED CW_E2E_STARTED
  _cw_missing_containers=$(cw_project_containers) || {
    cw_fail "run state is missing and compose containers could not be queried"
    return 1
  }
  _cw_missing_volumes=$(cw_project_volumes) || {
    cw_fail "run state is missing and compose volumes could not be queried"
    return 1
  }
  if [ -n "$_cw_missing_containers" ] || [ -n "$_cw_missing_volumes" ]; then
    cw_fail "run state is missing; refuse to claim down succeeded for existing project $CW_E2E_PROJECT"
    return 1
  fi
  cw_state_index_clear
  cw_log "run state is missing; no compose resources found for $CW_E2E_PROJECT"
  return 0
}

cw_state_load_index_for_dir() {
  _cw_index_dir=$1
  [ -f "$CW_E2E_STATE_DIR/current" ] || return 1
  _cw_index_evidence=$(sed -n 's/^evidence_dir=//p' \
    "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
  [ "$_cw_index_evidence" = "$_cw_index_dir" ] || return 1
  _cw_index_run=$(sed -n 's/^run_id=//p' \
    "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
  _cw_index_project=$(sed -n 's/^project=//p' \
    "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
  [ -n "$_cw_index_run" ] && [ -n "$_cw_index_project" ] || return 1
  CW_E2E_RUN_DIR=$_cw_index_dir
  CW_E2E_RUN_ID=$_cw_index_run
  CW_E2E_PROJECT=$_cw_index_project
  CW_E2E_RUN_GENERATION=$(sed -n 's/^generation=//p' \
    "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
  CW_E2E_OWNED=$(sed -n 's/^owned=//p' \
    "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
  CW_E2E_STARTED=$(sed -n 's/^started=//p' \
    "$CW_E2E_STATE_DIR/current" 2> /dev/null | tail -n 1)
  CW_E2E_OWNED=${CW_E2E_OWNED:-0}
  CW_E2E_STARTED=${CW_E2E_STARTED:-0}
  CW_E2E_CREATED_AT=
  CW_E2E_TMP=
  cw_e2e_defaults
  if command -v cw_state_load_extra > /dev/null 2>&1; then
    cw_state_load_extra
  fi
  export CW_E2E_RUN_DIR CW_E2E_RUN_ID CW_E2E_PROJECT
  export CW_E2E_RUN_GENERATION CW_E2E_OWNED CW_E2E_STARTED
  return 0
}

cw_state_snapshot() {
  _cw_snapshot_name=$1
  _cw_snapshot_dir=$CW_E2E_RUN_DIR/persistence
  mkdir -p "$_cw_snapshot_dir" "$CW_E2E_TMP"
  _cw_snapshot_cert=$CW_E2E_TMP/snapshot-$_cw_snapshot_name.pem
  _cw_snapshot_fp=
  if cw_fetch_cert alpha.certwarden.test "$_cw_snapshot_cert" &&
    [ -s "$_cw_snapshot_cert" ]; then
    _cw_snapshot_fp=$(cw_fingerprint "$_cw_snapshot_cert" 2> /dev/null || true)
    cw_record_cert "snapshot-$_cw_snapshot_name" "$_cw_snapshot_cert" || true
  fi
  _cw_snapshot_issued_json=$(cw_etcdctl get \
    /certwarden/issued/1 --print-value-only 2> /dev/null || true)
  _cw_snapshot_recorded=0
  if [ -n "$_cw_snapshot_issued_json" ]; then
    _cw_snapshot_recorded=$(printf '%s' "$_cw_snapshot_issued_json" |
      jq -r '.recorded_at // 0' 2> /dev/null || printf '0')
    cw_record_issued 1 || true
  fi
  _cw_snapshot_ssl_json=$(cw_admin_request "$CW_E2E_ADMIN_KEY" \
    /apisix/admin/ssls/1 2> /dev/null || true)
  _cw_snapshot_ssl_present=false
  _cw_snapshot_update=0
  if [ -n "$_cw_snapshot_ssl_json" ]; then
    _cw_snapshot_ssl_present=true
    _cw_snapshot_update=$(printf '%s' "$_cw_snapshot_ssl_json" |
      jq -r '.value.update_time // 0' 2> /dev/null || printf '0')
    cw_record_apisix 1 || true
  fi
  _cw_snapshot_etcd_id=$(cw_service_container_id etcd || true)
  _cw_snapshot_apisix_id=$(cw_service_container_id apisix || true)
  _cw_snapshot_etcd_started=$(cw_service_started_at etcd || true)
  _cw_snapshot_apisix_started=$(cw_service_started_at apisix || true)
  _cw_snapshot_volume_names=$(cw_project_volumes) || return 1
  _cw_snapshot_volumes=$(printf '%s\n' "$_cw_snapshot_volume_names" |
    jq -Rsc 'split("\n") | map(select(length > 0))' 2> /dev/null) ||
    return 1
  jq -n \
    --arg name "$_cw_snapshot_name" \
    --arg observed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg serving_sha256 "$_cw_snapshot_fp" \
    --argjson issued_recorded_at "${_cw_snapshot_recorded:-0}" \
    --argjson ssl_present "$_cw_snapshot_ssl_present" \
    --argjson ssl_update_time "${_cw_snapshot_update:-0}" \
    --arg etcd_container "$_cw_snapshot_etcd_id" \
    --arg apisix_container "$_cw_snapshot_apisix_id" \
    --arg etcd_started_at "$_cw_snapshot_etcd_started" \
    --arg apisix_started_at "$_cw_snapshot_apisix_started" \
    --argjson volumes "$_cw_snapshot_volumes" \
    '{
      name: $name,
      observed_at: $observed_at,
      serving_sha256: $serving_sha256,
      issued_recorded_at: $issued_recorded_at,
      ssl_present: $ssl_present,
      ssl_update_time: $ssl_update_time,
      etcd_container: $etcd_container,
      apisix_container: $apisix_container,
      etcd_started_at: $etcd_started_at,
      apisix_started_at: $apisix_started_at,
      volumes: $volumes
    }' > "$_cw_snapshot_dir/$_cw_snapshot_name.json"
}

cw_snapshot_field() {
  jq -r "$2 // empty" "$1" 2> /dev/null
}

cw_assert_snapshot_preserved() {
  _cw_preserve_before=$1
  _cw_preserve_after=$2
  if [ ! -f "$_cw_preserve_before" ] || [ ! -f "$_cw_preserve_after" ]; then
    cw_fail "state snapshot is missing"
    return 1
  fi
  _cw_preserve_before_fp=$(cw_snapshot_field "$_cw_preserve_before" \
    .serving_sha256)
  _cw_preserve_after_fp=$(cw_snapshot_field "$_cw_preserve_after" \
    .serving_sha256)
  if [ -z "$_cw_preserve_before_fp" ] ||
    [ "$_cw_preserve_before_fp" != "$_cw_preserve_after_fp" ]; then
    cw_fail "serving Certificate fingerprint changed"
    return 1
  fi
  _cw_preserve_before_issued=$(cw_snapshot_field "$_cw_preserve_before" \
    .issued_recorded_at)
  _cw_preserve_after_issued=$(cw_snapshot_field "$_cw_preserve_after" \
    .issued_recorded_at)
  if [ -z "$_cw_preserve_before_issued" ] ||
    [ "$_cw_preserve_before_issued" != "$_cw_preserve_after_issued" ]; then
    cw_fail "issued copy recorded_at changed"
    return 1
  fi
  _cw_preserve_before_update=$(cw_snapshot_field "$_cw_preserve_before" \
    .ssl_update_time)
  _cw_preserve_after_update=$(cw_snapshot_field "$_cw_preserve_after" \
    .ssl_update_time)
  if [ -z "$_cw_preserve_before_update" ] ||
    [ -z "$_cw_preserve_after_update" ] ||
    [ "$_cw_preserve_before_update" = 0 ] ||
    [ "$_cw_preserve_after_update" = 0 ] ||
    [ "$_cw_preserve_before_update" != "$_cw_preserve_after_update" ]; then
    cw_fail "SSL resource update_time changed (Admin write)"
    return 1
  fi
}

cw_assert_snapshot_reinitialized() {
  _cw_reinit_before=$1
  _cw_reinit_after=$2
  if [ ! -f "$_cw_reinit_before" ] || [ ! -f "$_cw_reinit_after" ]; then
    cw_fail "state snapshot is missing"
    return 1
  fi
  _cw_reinit_before_fp=$(cw_snapshot_field "$_cw_reinit_before" \
    .serving_sha256)
  _cw_reinit_after_fp=$(cw_snapshot_field "$_cw_reinit_after" \
    .serving_sha256)
  if [ -z "$_cw_reinit_before_fp" ] || [ -z "$_cw_reinit_after_fp" ] ||
    [ "$_cw_reinit_before_fp" = "$_cw_reinit_after_fp" ]; then
    cw_fail "serving Certificate fingerprint did not change"
    return 1
  fi
  _cw_reinit_before_issued=$(cw_snapshot_field "$_cw_reinit_before" \
    .issued_recorded_at)
  _cw_reinit_after_issued=$(cw_snapshot_field "$_cw_reinit_after" \
    .issued_recorded_at)
  case $_cw_reinit_before_issued in
    '' | *[!0-9]*)
      cw_fail "issued copy recorded_at is invalid"; return 1
      ;;
  esac
  case $_cw_reinit_after_issued in
    '' | *[!0-9]*)
      cw_fail "issued copy recorded_at is invalid"; return 1
      ;;
  esac
  if [ "$_cw_reinit_after_issued" -le "$_cw_reinit_before_issued" ]; then
    cw_fail "issued copy recorded_at did not advance"
    return 1
  fi
}

cw_record_etcd() {
  mkdir -p "$CW_E2E_RUN_DIR/etcd"
  _cw_etcd_health=$(curl --silent --show-error \
    "http://127.0.0.1:$CW_E2E_ETCD_PORT/health" 2> /dev/null || true)
  if [ -n "$_cw_etcd_health" ]; then
    printf '%s' "$_cw_etcd_health" | jq . \
      > "$CW_E2E_RUN_DIR/etcd/health.json" 2> /dev/null ||
      printf '%s\n' "$_cw_etcd_health" > "$CW_E2E_RUN_DIR/etcd/health.txt"
  fi
  cw_etcdctl endpoint status --write-out=json \
    > "$CW_E2E_RUN_DIR/etcd/status.json" 2> /dev/null || true
}
