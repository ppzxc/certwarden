#!/bin/sh
# shellcheck disable=SC2153
# topology.sh: extracted from harness.sh.
# Sourced by harness.sh; definitions only.

cw_etcdctl_member() {
  _cw_etcdctl_member_service=$1
  shift
  timeout 10s docker compose -p "$CW_E2E_PROJECT" \
    -f "$CW_E2E_COMPOSE_FILE" exec -T "$_cw_etcdctl_member_service" \
    etcdctl --endpoints=http://127.0.0.1:2379 "$@"
}

cw_cluster_etcdctl() {
  for _cw_cluster_etcdctl_service in etcd1 etcd2 etcd3; do
    if _cw_cluster_etcdctl_out=$(cw_etcdctl_member \
      "$_cw_cluster_etcdctl_service" "$@"); then
      printf '%s\n' "$_cw_cluster_etcdctl_out"
      return 0
    fi
  done
  return 1
}

cw_cluster_etcd_health_port() {
  curl --silent --fail --connect-timeout 2 --max-time 5 \
    "http://127.0.0.1:$1/health" > /dev/null 2>&1
}

cw_cluster_check_etcd() {
  for _cw_check_etcd_port in \
    "$CW_E2E_ETCD1_PORT" \
    "$CW_E2E_ETCD2_PORT" \
    "$CW_E2E_ETCD3_PORT"
  do
    cw_cluster_etcd_health_port "$_cw_check_etcd_port" || return 1
  done
}

cw_cluster_member_list() {
  cw_etcdctl member list --write-out=json
}

cw_cluster_endpoint_status() {
  cw_etcdctl endpoint status --cluster --write-out=json
}

cw_cluster_check_quorum() {
  _cw_quorum_members=$(cw_cluster_member_list 2> /dev/null) || return 1
  printf '%s' "$_cw_quorum_members" | jq -e '
    (.members | length) == 3
    and (([.members[].name] | sort) == ["etcd1", "etcd2", "etcd3"])
  ' > /dev/null || return 1
  cw_check_etcd || return 1
  _cw_quorum_status=$(cw_cluster_endpoint_status 2> /dev/null) || return 1
  printf '%s' "$_cw_quorum_status" | jq -e '
    length == 3
    and ((map(.Status.leader) | unique | length) == 1)
    and ((map(.Status.leader)[0]) != 0)
  ' > /dev/null
}

cw_cluster_admin_status_for() {
  _cw_cluster_admin_status_port=$1
  _cw_cluster_admin_status_key=$2
  _cw_cluster_admin_status_path=$3
  (
    CW_E2E_APISIX_ADMIN_PORT=$_cw_cluster_admin_status_port
    export CW_E2E_APISIX_ADMIN_PORT
    cw_admin_status "$_cw_cluster_admin_status_key" \
      "$_cw_cluster_admin_status_path"
  )
}

cw_cluster_admin_request_for() {
  _cw_cluster_admin_request_port=$1
  _cw_cluster_admin_request_key=$2
  _cw_cluster_admin_request_path=$3
  (
    CW_E2E_APISIX_ADMIN_PORT=$_cw_cluster_admin_request_port
    export CW_E2E_APISIX_ADMIN_PORT
    cw_admin_request "$_cw_cluster_admin_request_key" \
      "$_cw_cluster_admin_request_path"
  )
}

cw_cluster_admin_delete_for() {
  _cw_cluster_admin_delete_port=$1
  _cw_cluster_admin_delete_key=$2
  _cw_cluster_admin_delete_path=$3
  curl --silent --show-error --max-time 5 --request DELETE \
    --header "X-API-KEY: $_cw_cluster_admin_delete_key" \
    --output /dev/null --write-out '%{http_code}' \
    "http://127.0.0.1:$_cw_cluster_admin_delete_port$_cw_cluster_admin_delete_path" \
    2> /dev/null || printf '000'
}

cw_cluster_ssl_update_time() {
  _cw_cluster_update_port=$1
  _cw_cluster_update_id=${2:-1}
  _cw_cluster_update_json=$(cw_cluster_admin_request_for \
    "$_cw_cluster_update_port" "$CW_E2E_ADMIN_KEY" \
    "/apisix/admin/ssls/$_cw_cluster_update_id") || return 1
  printf '%s' "$_cw_cluster_update_json" | jq -er '
    if (.value.update_time | type) == "number"
    then .value.update_time
    else error("update_time is unavailable") end
  '
}

cw_cluster_check_apisix_one() {
  _cw_cluster_check_apisix_code=$(cw_cluster_admin_status_for \
    "$1" "$CW_E2E_ADMIN_KEY" /apisix/admin/ssls/1)
  [ "$_cw_cluster_check_apisix_code" = 200 ] ||
    [ "$_cw_cluster_check_apisix_code" = 404 ]
}

cw_cluster_check_apisix() {
  for _cw_check_apisix_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    cw_cluster_check_apisix_one "$_cw_check_apisix_port" || return 1
  done
}

cw_cluster_doctor_admin() {
  _cw_cluster_doctor_admin_port=$1
  _cw_cluster_doctor_admin_code=$(cw_cluster_admin_status_for \
    "$_cw_cluster_doctor_admin_port" "$CW_E2E_ADMIN_KEY" \
    /apisix/admin/ssls/1)
  _cw_cluster_doctor_viewer_code=$(cw_cluster_admin_status_for \
    "$_cw_cluster_doctor_admin_port" "$CW_E2E_VIEWER_KEY" \
    /apisix/admin/ssls/1)
  _cw_cluster_doctor_bad_code=$(cw_cluster_admin_status_for \
    "$_cw_cluster_doctor_admin_port" bad /apisix/admin/ssls/1)
  printf '     admin=%s viewer=%s invalid=%s\n' \
    "$_cw_cluster_doctor_admin_code" \
    "$_cw_cluster_doctor_viewer_code" \
    "$_cw_cluster_doctor_bad_code"
  { [ "$_cw_cluster_doctor_admin_code" = 200 ] ||
    [ "$_cw_cluster_doctor_admin_code" = 404 ]; } || return 1
  { [ "$_cw_cluster_doctor_viewer_code" = 200 ] ||
    [ "$_cw_cluster_doctor_viewer_code" = 404 ]; } || return 1
  [ "$_cw_cluster_doctor_bad_code" = 401 ] ||
    [ "$_cw_cluster_doctor_bad_code" = 403 ]
}

cw_cluster_up_start() {
  mkdir -p "$CW_E2E_RUN_DIR/up"
  _cw_cluster_up_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_cluster_up_rc=0
  _cw_cluster_up_foreign_rc=0
  _cw_cluster_up_foreign=$(cw_project_containers) ||
    _cw_cluster_up_foreign_rc=$?
  if [ "$_cw_cluster_up_foreign_rc" -ne 0 ]; then
    cw_fail "could not inspect compose containers before cluster up"
    _cw_cluster_up_rc=1
  elif [ -n "$_cw_cluster_up_foreign" ] &&
    [ "${CW_E2E_OWNED:-0}" != 1 ]; then
    cw_log "compose project $CW_E2E_PROJECT already exists and is not owned"
    _cw_cluster_up_rc=1
  else
    CW_E2E_OWNED=1
    CW_E2E_STARTED=1
    export CW_E2E_OWNED CW_E2E_STARTED
    if [ "${CW_E2E_ALL_ACTIVE:-0}" = 1 ]; then
      CW_E2E_ALL_OWNS=1
      export CW_E2E_ALL_OWNS
    fi
    cw_state_write || _cw_cluster_up_rc=$?
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_compose build certwarden-a || _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      docker image inspect --format '{{json .}}' certwarden:e2e \
        2> /dev/null |
        jq '{id: .Id, tags: .RepoTags, created: .Created}' \
          > "$CW_E2E_RUN_DIR/up/build.json" 2> /dev/null || true
      cw_compose up -d etcd1 etcd2 etcd3 pebble challtestsrv ||
        _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_wait_for "etcd1" cw_cluster_etcd_health_port \
        "$CW_E2E_ETCD1_PORT" || _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_wait_for "etcd2" cw_cluster_etcd_health_port \
        "$CW_E2E_ETCD2_PORT" || _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_wait_for "etcd3" cw_cluster_etcd_health_port \
        "$CW_E2E_ETCD3_PORT" || _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_wait_for "etcd quorum" cw_cluster_check_quorum ||
        _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_wait_for challtestsrv cw_check_challtestsrv ||
        _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_wait_for Pebble cw_check_pebble || _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_compose up -d apisix1 apisix2 apisix3 ||
        _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_wait_for "APISIX 1" cw_cluster_check_apisix_one \
        "$CW_E2E_APISIX1_ADMIN_PORT" || _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_wait_for "APISIX 2" cw_cluster_check_apisix_one \
        "$CW_E2E_APISIX2_ADMIN_PORT" || _cw_cluster_up_rc=$?
    fi
    if [ "$_cw_cluster_up_rc" -eq 0 ]; then
      cw_wait_for "APISIX 3" cw_cluster_check_apisix_one \
        "$CW_E2E_APISIX3_ADMIN_PORT" || _cw_cluster_up_rc=$?
    fi
  fi
  jq -n \
    --arg started_at "$_cw_cluster_up_started_at" \
    --argjson rc "$_cw_cluster_up_rc" \
    --arg project "$CW_E2E_PROJECT" \
    '{started_at: $started_at, rc: $rc, project: $project,
      topology: "single-host-3-node-simulation"}' \
    > "$CW_E2E_RUN_DIR/up/result.json"
  if [ "$_cw_cluster_up_rc" -ne 0 ]; then
    cw_collect_logs || true
  fi
  _cw_cluster_up_manifest_rc=0
  cw_manifest_write "$_cw_cluster_up_rc" up ||
    _cw_cluster_up_manifest_rc=$?
  if [ "$_cw_cluster_up_rc" -eq 0 ] &&
    [ "$_cw_cluster_up_manifest_rc" -ne 0 ]; then
    _cw_cluster_up_rc=$_cw_cluster_up_manifest_rc
  fi
  return "$_cw_cluster_up_rc"
}

cw_cluster_doctor_checks() {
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
  _cw_doctor_run 'challtestsrv HTTP port' cw_doctor_port \
    challtestsrv-http "$CW_E2E_CHALLTESTSRV_HTTP_PORT" tcp
  _cw_doctor_run 'etcd1 port' cw_doctor_port etcd1 \
    "$CW_E2E_ETCD1_PORT" tcp
  _cw_doctor_run 'etcd2 port' cw_doctor_port etcd2 \
    "$CW_E2E_ETCD2_PORT" tcp
  _cw_doctor_run 'etcd3 port' cw_doctor_port etcd3 \
    "$CW_E2E_ETCD3_PORT" tcp
  _cw_doctor_run 'APISIX 1 Admin port' cw_doctor_port apisix1-admin \
    "$CW_E2E_APISIX1_ADMIN_PORT" tcp
  _cw_doctor_run 'APISIX 2 Admin port' cw_doctor_port apisix2-admin \
    "$CW_E2E_APISIX2_ADMIN_PORT" tcp
  _cw_doctor_run 'APISIX 3 Admin port' cw_doctor_port apisix3-admin \
    "$CW_E2E_APISIX3_ADMIN_PORT" tcp
  _cw_doctor_run 'APISIX 1 serving port' cw_doctor_port apisix1-ssl \
    "$CW_E2E_APISIX1_SSL_PORT" tcp
  _cw_doctor_run 'APISIX 2 serving port' cw_doctor_port apisix2-ssl \
    "$CW_E2E_APISIX2_SSL_PORT" tcp
  _cw_doctor_run 'APISIX 3 serving port' cw_doctor_port apisix3-ssl \
    "$CW_E2E_APISIX3_SSL_PORT" tcp
  _cw_doctor_run 'APISIX 1 Admin authentication' \
    cw_cluster_doctor_admin "$CW_E2E_APISIX1_ADMIN_PORT"
  _cw_doctor_run 'APISIX 2 Admin authentication' \
    cw_cluster_doctor_admin "$CW_E2E_APISIX2_ADMIN_PORT"
  _cw_doctor_run 'APISIX 3 Admin authentication' \
    cw_cluster_doctor_admin "$CW_E2E_APISIX3_ADMIN_PORT"
  _cw_doctor_run Pebble cw_check_pebble
  _cw_doctor_run challtestsrv cw_check_challtestsrv
  _cw_doctor_run 'etcd members and quorum' cw_cluster_check_quorum
  _cw_doctor_run 'APISIX 1' cw_cluster_check_apisix_one \
    "$CW_E2E_APISIX1_ADMIN_PORT"
  _cw_doctor_run 'APISIX 2' cw_cluster_check_apisix_one \
    "$CW_E2E_APISIX2_ADMIN_PORT"
  _cw_doctor_run 'APISIX 3' cw_cluster_check_apisix_one \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  if [ "$_cw_doctor_failures" -eq 0 ]; then
    printf 'doctor ok\n'
    return 0
  fi
  printf 'doctor failed: %s check(s)\n' "$_cw_doctor_failures"
  return 1
}

cw_cluster_cmd_collect() {
  if ! cw_run_open; then
    cw_fail "no run to collect"
    return 1
  fi
  mkdir -p "$CW_E2E_RUN_DIR/certificates" "$CW_E2E_RUN_DIR/issued" \
    "$CW_E2E_RUN_DIR/locks" "$CW_E2E_RUN_DIR/apisix" \
    "$CW_E2E_RUN_DIR/etcd" "$CW_E2E_RUN_DIR/logs"
  if [ -n "${CW_E2E_TMP:-}" ]; then
    mkdir -p "$CW_E2E_TMP"
  fi
  if [ ! -f "$CW_E2E_RUN_DIR/doctor/doctor.rc" ]; then
    cw_doctor || true
  fi
  for _cw_collect_spec in \
    "apisix1:$CW_E2E_APISIX1_SSL_PORT" \
    "apisix2:$CW_E2E_APISIX2_SSL_PORT" \
    "apisix3:$CW_E2E_APISIX3_SSL_PORT"
  do
    _cw_collect_node=${_cw_collect_spec%%:*}
    _cw_collect_port=${_cw_collect_spec#*:}
    for _cw_collect_sni in \
      alpha.certwarden.test \
      beta.certwarden.test
    do
      _cw_collect_name=$_cw_collect_node-${_cw_collect_sni%%.*}
      if cw_cluster_fetch_cert "$_cw_collect_port" "$_cw_collect_sni" \
        "$CW_E2E_TMP/$_cw_collect_name.pem" &&
        [ -s "$CW_E2E_TMP/$_cw_collect_name.pem" ]; then
        cw_record_cert "$_cw_collect_name" \
          "$CW_E2E_TMP/$_cw_collect_name.pem" || true
      fi
    done
  done
  if cw_check_etcd; then
    _cw_collect_keys=$(cw_etcdctl get --prefix /certwarden/issued \
      --keys-only 2> /dev/null || true)
    for _cw_collect_key in $_cw_collect_keys; do
      _cw_collect_id=${_cw_collect_key##*/}
      [ -n "$_cw_collect_id" ] || continue
      cw_record_issued "$_cw_collect_id" || true
    done
    cw_record_lock || true
    cw_cluster_record_etcd || true
    cw_cluster_record_apisix_all || true
  fi
  _cw_cluster_collect_rc=0
  cw_collect_logs || _cw_cluster_collect_rc=$?
  if [ "$_cw_cluster_collect_rc" -eq 0 ]; then
    cw_manifest_write 0 collect || _cw_cluster_collect_rc=$?
  else
    cw_manifest_write "$_cw_cluster_collect_rc" collect || true
  fi
  cw_security_gate "$_cw_cluster_collect_rc" || _cw_cluster_collect_rc=$?
  return "$_cw_cluster_collect_rc"
}

cw_cluster_cmd_drive() {
  if ! cw_run_open; then
    cw_fail "no staged run; call up first"
    return 1
  fi
  if [ "${CW_E2E_STARTED:-0}" != 1 ]; then
    # shellcheck disable=SC2153 # CW_E2E_RUN_ID is assigned by cw_run_open.
    cw_fail "run $CW_E2E_RUN_ID is not up"
    return 1
  fi
  if [ "$#" -eq 0 ]; then
    set -- all
  fi
  _cw_cluster_drive_rc=0
  for _cw_cluster_drive_feature in "$@"; do
    case $_cw_cluster_drive_feature in
      all)
        cw_drive_one all cw_cluster_feature_all || _cw_cluster_drive_rc=$?
        ;;
      issuance | first-issuance | initial-issuance)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_feature_cluster_issuance || _cw_cluster_drive_rc=$?
        ;;
      contention | concurrent-contention | concurrent-cycles)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_feature_cluster_contention || _cw_cluster_drive_rc=$?
        ;;
      keep | cluster-keep)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_feature_cluster_keep || _cw_cluster_drive_rc=$?
        ;;
      contexts | context-cycles)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_feature_cluster_contexts || _cw_cluster_drive_rc=$?
        ;;
      renewal | cluster-renewal)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_feature_cluster_renewal || _cw_cluster_drive_rc=$?
        ;;
      propagation | three-apisix-propagation)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_feature_cluster_propagation || _cw_cluster_drive_rc=$?
        ;;
      domain-expansion | domain-change)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_scenario_cluster_domain_expansion || _cw_cluster_drive_rc=$?
        ;;
      multi-domain-ha)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_scenario_cluster_multi_domain_ha || _cw_cluster_drive_rc=$?
        ;;
      apisix-failure | apisix-restart)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_scenario_apisix_failure || _cw_cluster_drive_rc=$?
        ;;
      ca-dns-failure | ca-dns | dependency-failure)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_scenario_ca_dns_failure || _cw_cluster_drive_rc=$?
        ;;
      failure-recovery | nightly-failures)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_scenario_failure_recovery || _cw_cluster_drive_rc=$?
        ;;
      etcd-one-member-down | one-member-down | quorum-one)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_scenario_etcd_one_member_down || _cw_cluster_drive_rc=$?
        ;;
      etcd-quorum-loss | quorum-loss | two-members-down)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_scenario_etcd_quorum_loss || _cw_cluster_drive_rc=$?
        ;;
      etcd-rolling-restart | rolling-restart | etcd-rolling)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_scenario_etcd_rolling_restart || _cw_cluster_drive_rc=$?
        ;;
      etcd-quorum-nightly | quorum-nightly | etcd-failure-matrix)
        cw_drive_one "$_cw_cluster_drive_feature" \
          cw_scenario_etcd_quorum_nightly || _cw_cluster_drive_rc=$?
        ;;
      restart-process | cluster-restart-process | cluster-process-restart)
        cw_drive_one cluster-restart-process \
          cw_scenario_cluster_restart_process || _cw_cluster_drive_rc=$?
        ;;
      recreate-preserve | cluster-recreate-preserve)
        cw_drive_one cluster-recreate-preserve \
          cw_scenario_cluster_recreate_preserve || _cw_cluster_drive_rc=$?
        ;;
      reinit-volumes | cluster-reinit-volumes)
        cw_drive_one cluster-reinit-volumes \
          cw_scenario_cluster_reinit_volumes || _cw_cluster_drive_rc=$?
        ;;
      restart-simultaneous | cluster-restart-simultaneous | \
        simultaneous-restart)
        cw_drive_one cluster-restart-simultaneous \
          cw_scenario_cluster_restart_simultaneous ||
          _cw_cluster_drive_rc=$?
        ;;
      restart-ordered | cluster-restart-ordered | ordered-restart)
        cw_drive_one cluster-restart-ordered \
          cw_scenario_cluster_restart_ordered || _cw_cluster_drive_rc=$?
        ;;
      restart-matrix | cluster-restart-matrix)
        cw_drive_one restart-matrix cw_scenario_restart_matrix ||
          _cw_cluster_drive_rc=$?
        ;;
      *)
        cw_fail "unknown feature $_cw_cluster_drive_feature"
        _cw_cluster_drive_rc=2
        ;;
    esac
    if [ "$_cw_cluster_drive_rc" -ne 0 ]; then
      break
    fi
    cw_cmd_collect || _cw_cluster_drive_rc=$?
  done
  _cw_cluster_drive_manifest_rc=0
  cw_manifest_write "$_cw_cluster_drive_rc" drive ||
    _cw_cluster_drive_manifest_rc=$?
  if [ "$_cw_cluster_drive_rc" -eq 0 ] &&
    [ "$_cw_cluster_drive_manifest_rc" -ne 0 ]; then
    _cw_cluster_drive_rc=$_cw_cluster_drive_manifest_rc
  fi
  cw_security_gate "$_cw_cluster_drive_rc" || _cw_cluster_drive_rc=$?
  return "$_cw_cluster_drive_rc"
}
