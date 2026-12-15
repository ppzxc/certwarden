#!/bin/sh
# doctor.sh: extracted from harness.sh.
# Sourced by harness.sh; definitions only.

cw_doctor_build() {
  _cw_doctor_image=$(docker image inspect --format '{{.Id}}' \
    certwarden:e2e 2> /dev/null) || return 1
  [ -n "$_cw_doctor_image" ] || return 1
  _cw_doctor_build_file=$CW_E2E_RUN_DIR/up/build.json
  if [ ! -f "$_cw_doctor_build_file" ]; then
    printf '     expected build metadata is missing: %s\n' \
      "$_cw_doctor_build_file"
    return 1
  fi
  _cw_doctor_expected=$(jq -r '.id // empty' \
    "$_cw_doctor_build_file" 2> /dev/null) || return 1
  if [ -z "$_cw_doctor_expected" ]; then
    printf '     expected build id is missing from %s\n' \
      "$_cw_doctor_build_file"
    return 1
  fi
  if [ "$_cw_doctor_image" != "$_cw_doctor_expected" ]; then
    printf '     certwarden:e2e %s does not match expected %s\n' \
      "$_cw_doctor_image" "$_cw_doctor_expected"
    return 1
  fi
  printf '     certwarden:e2e %s matches up/build.json\n' \
    "$_cw_doctor_image"
}

cw_doctor_project() {
  if ! _cw_doctor_containers=$(cw_project_containers); then
    printf '     could not inspect compose containers for project %s\n' \
      "$CW_E2E_PROJECT"
    return 1
  fi
  if [ -z "$_cw_doctor_containers" ]; then
    printf '     no containers for project %s\n' "$CW_E2E_PROJECT"
    [ "${CW_E2E_STARTED:-0}" = 1 ] && return 1
    return 0
  fi
  if [ "${CW_E2E_OWNED:-0}" != 1 ]; then
    printf '     project %s exists but this run does not own it\n' \
      "$CW_E2E_PROJECT"
    return 1
  fi
  printf '%s\n' "$_cw_doctor_containers" | while IFS= read -r _cw_doctor_line; do
    printf '     %s\n' "$_cw_doctor_line"
  done
}

cw_doctor_port() {
  _cw_doctor_port_name=$1
  _cw_doctor_port_number=$2
  _cw_doctor_port_proto=$3
  _cw_doctor_owner=$(cw_port_owner "$_cw_doctor_port_number" \
    "$_cw_doctor_port_proto") || _cw_doctor_owner=
  case $_cw_doctor_owner in
    "$CW_E2E_PROJECT "*)
      printf '     %s port %s/%s owned by %s\n' \
        "$_cw_doctor_port_name" "$_cw_doctor_port_number" \
        "$_cw_doctor_port_proto" "$_cw_doctor_owner"
      return 0
      ;;
    '')
      if [ "${CW_E2E_STARTED:-0}" = 1 ]; then
        printf '     %s port %s/%s is not listening\n' \
          "$_cw_doctor_port_name" "$_cw_doctor_port_number" \
          "$_cw_doctor_port_proto"
        return 1
      fi
      printf '     %s port %s/%s is free\n' \
        "$_cw_doctor_port_name" "$_cw_doctor_port_number" \
        "$_cw_doctor_port_proto"
      return 0
      ;;
    *)
      printf '     %s port %s/%s has foreign owner %s\n' \
        "$_cw_doctor_port_name" "$_cw_doctor_port_number" \
        "$_cw_doctor_port_proto" "$_cw_doctor_owner"
      return 1
      ;;
  esac
}

cw_doctor_admin() {
  _cw_doctor_admin_code=$(cw_admin_status "$CW_E2E_ADMIN_KEY" \
    /apisix/admin/ssls/1)
  _cw_doctor_viewer_code=$(cw_admin_status "$CW_E2E_VIEWER_KEY" \
    /apisix/admin/ssls/1)
  _cw_doctor_bad_code=$(cw_admin_status bad /apisix/admin/ssls/1)
  printf '     admin=%s viewer=%s invalid=%s\n' \
    "$_cw_doctor_admin_code" "$_cw_doctor_viewer_code" \
    "$_cw_doctor_bad_code"
  { [ "$_cw_doctor_admin_code" = 200 ] || [ "$_cw_doctor_admin_code" = 404 ]; } ||
    return 1
  { [ "$_cw_doctor_viewer_code" = 200 ] || [ "$_cw_doctor_viewer_code" = 404 ]; } ||
    return 1
  [ "$_cw_doctor_bad_code" = 401 ] || [ "$_cw_doctor_bad_code" = 403 ]
}

cw_doctor_checks() {
  if command -v cw_cluster_doctor_checks > /dev/null 2>&1; then
    cw_cluster_doctor_checks
    return
  fi
  _cw_doctor_failures=0
  _cw_doctor_run() {
    _cw_doctor_name=$1
    shift
    printf 'check: %s\n' "$_cw_doctor_name"
    if "$@"; then
      printf 'ok: %s\n' "$_cw_doctor_name"
    else
      printf 'fail: %s\n' "$_cw_doctor_name"
      _cw_doctor_failures=$((_cw_doctor_failures + 1))
    fi
  }
  _cw_doctor_run build cw_doctor_build
  _cw_doctor_run 'compose project' cw_doctor_project
  _cw_doctor_run 'pebble port' cw_doctor_port pebble \
    "$CW_E2E_PEBBLE_PORT" tcp
  _cw_doctor_run 'pebble management port' cw_doctor_port pebble-mgmt \
    "$CW_E2E_PEBBLE_MGMT_PORT" tcp
  _cw_doctor_run 'challtestsrv DNS port' cw_doctor_port challtestsrv-dns \
    "$CW_E2E_CHALLTESTSRV_DNS_PORT" udp
  _cw_doctor_run 'challtestsrv HTTP port' cw_doctor_port challtestsrv-http \
    "$CW_E2E_CHALLTESTSRV_HTTP_PORT" tcp
  _cw_doctor_run 'etcd port' cw_doctor_port etcd "$CW_E2E_ETCD_PORT" tcp
  _cw_doctor_run 'APISIX Admin port' cw_doctor_port apisix-admin \
    "$CW_E2E_APISIX_ADMIN_PORT" tcp
  _cw_doctor_run 'APISIX serving port' cw_doctor_port apisix-ssl \
    "$CW_E2E_APISIX_SSL_PORT" tcp
  _cw_doctor_run 'Admin authentication' cw_doctor_admin
  _cw_doctor_run Pebble cw_check_pebble
  _cw_doctor_run challtestsrv cw_check_challtestsrv
  _cw_doctor_run etcd cw_check_etcd
  _cw_doctor_run APISIX cw_check_apisix
  if [ "$_cw_doctor_failures" -eq 0 ]; then
    printf 'doctor ok\n'
    return 0
  fi
  printf 'doctor failed: %s check(s)\n' "$_cw_doctor_failures"
  return 1
}

cw_doctor() {
  mkdir -p "$CW_E2E_RUN_DIR/doctor"
  _cw_doctor_rc=0
  cw_doctor_checks > "$CW_E2E_RUN_DIR/doctor/doctor.txt" 2>&1 ||
    _cw_doctor_rc=$?
  printf '%s\n' "$_cw_doctor_rc" > "$CW_E2E_RUN_DIR/doctor/doctor.rc"
  _cw_doctor_result=failure
  [ "$_cw_doctor_rc" -eq 0 ] && _cw_doctor_result=success
  jq -n --argjson rc "$_cw_doctor_rc" \
    --arg result "$_cw_doctor_result" \
    --arg output "$(cat "$CW_E2E_RUN_DIR/doctor/doctor.txt")" \
    '{rc: $rc, result: $result, output: $output}' \
    > "$CW_E2E_RUN_DIR/doctor/doctor.json"
  cat "$CW_E2E_RUN_DIR/doctor/doctor.txt"
  return "$_cw_doctor_rc"
}
