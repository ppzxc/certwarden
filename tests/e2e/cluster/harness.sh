#!/bin/sh
# Three-Node single-host cluster E2E stages and evidence helpers.
# Sourced by cluster/run.sh. Reuses tests/e2e/harness.sh primitives.

CW_E2E_ROOT=${CW_E2E_ROOT:-$(CDPATH='' cd -- "$(dirname "$0")/../../.." && pwd)}
CW_E2E_DIR=${CW_E2E_DIR:-$CW_E2E_ROOT/tests/e2e}
CW_E2E_CLUSTER_DIR=${CW_E2E_CLUSTER_DIR:-$CW_E2E_DIR/cluster}
CW_E2E_COMPOSE_FILE=${CW_E2E_COMPOSE_FILE:-$CW_E2E_CLUSTER_DIR/compose.yml}
CW_E2E_EVIDENCE_ROOT=${CW_E2E_EVIDENCE_ROOT:-$CW_E2E_ROOT/.e2e-evidence}
CW_E2E_STATE_DIR=${CW_E2E_STATE_DIR:-$CW_E2E_EVIDENCE_ROOT/cluster-state}
CW_E2E_RUN_POINTER=${CW_E2E_RUN_POINTER:-$CW_E2E_EVIDENCE_ROOT/cluster-current}
CW_E2E_RUN_PREFIX=${CW_E2E_RUN_PREFIX:-cluster-}
CW_E2E_SCENARIO_DIR=${CW_E2E_SCENARIO_DIR:-$CW_E2E_CLUSTER_DIR/scenarios}
CW_E2E_TOPOLOGY=${CW_E2E_TOPOLOGY:-single-host-3-node-simulation}
CW_E2E_SIMULATION=${CW_E2E_SIMULATION:-true}
export CW_E2E_ROOT CW_E2E_DIR CW_E2E_CLUSTER_DIR CW_E2E_COMPOSE_FILE
export CW_E2E_EVIDENCE_ROOT CW_E2E_STATE_DIR CW_E2E_RUN_POINTER
export CW_E2E_RUN_PREFIX CW_E2E_SCENARIO_DIR CW_E2E_TOPOLOGY CW_E2E_SIMULATION

cw_cluster_defaults() {
  CW_E2E_PEBBLE_PORT=${CW_E2E_PEBBLE_PORT:-34000}
  CW_E2E_PEBBLE_MGMT_PORT=${CW_E2E_PEBBLE_MGMT_PORT:-35000}
  CW_E2E_CHALLTESTSRV_DNS_PORT=${CW_E2E_CHALLTESTSRV_DNS_PORT:-38053}
  CW_E2E_CHALLTESTSRV_HTTP_PORT=${CW_E2E_CHALLTESTSRV_HTTP_PORT:-38055}
  CW_E2E_ETCD1_PORT=${CW_E2E_ETCD1_PORT:-32379}
  CW_E2E_ETCD2_PORT=${CW_E2E_ETCD2_PORT:-32380}
  CW_E2E_ETCD3_PORT=${CW_E2E_ETCD3_PORT:-32381}
  CW_E2E_APISIX1_ADMIN_PORT=${CW_E2E_APISIX1_ADMIN_PORT:-39180}
  CW_E2E_APISIX2_ADMIN_PORT=${CW_E2E_APISIX2_ADMIN_PORT:-39181}
  CW_E2E_APISIX3_ADMIN_PORT=${CW_E2E_APISIX3_ADMIN_PORT:-39182}
  CW_E2E_APISIX1_SSL_PORT=${CW_E2E_APISIX1_SSL_PORT:-39443}
  CW_E2E_APISIX2_SSL_PORT=${CW_E2E_APISIX2_SSL_PORT:-39444}
  CW_E2E_APISIX3_SSL_PORT=${CW_E2E_APISIX3_SSL_PORT:-39445}
  CW_E2E_ETCD_PORT=$CW_E2E_ETCD1_PORT
  CW_E2E_APISIX_ADMIN_PORT=$CW_E2E_APISIX1_ADMIN_PORT
  CW_E2E_APISIX_SSL_PORT=$CW_E2E_APISIX1_SSL_PORT
  export CW_E2E_PEBBLE_PORT CW_E2E_PEBBLE_MGMT_PORT
  export CW_E2E_CHALLTESTSRV_DNS_PORT CW_E2E_CHALLTESTSRV_HTTP_PORT
  export CW_E2E_ETCD1_PORT CW_E2E_ETCD2_PORT CW_E2E_ETCD3_PORT
  export CW_E2E_APISIX1_ADMIN_PORT CW_E2E_APISIX2_ADMIN_PORT
  export CW_E2E_APISIX3_ADMIN_PORT
  export CW_E2E_APISIX1_SSL_PORT CW_E2E_APISIX2_SSL_PORT
  export CW_E2E_APISIX3_SSL_PORT
  export CW_E2E_ETCD_PORT CW_E2E_APISIX_ADMIN_PORT CW_E2E_APISIX_SSL_PORT
}

cw_cluster_defaults

# shellcheck disable=SC1091
. "$CW_E2E_DIR/harness.sh"

cw_state_write_extra() {
  printf 'CW_E2E_ETCD1_PORT=%s\n' "$(cw_sh_quote "$CW_E2E_ETCD1_PORT")"
  printf 'CW_E2E_ETCD2_PORT=%s\n' "$(cw_sh_quote "$CW_E2E_ETCD2_PORT")"
  printf 'CW_E2E_ETCD3_PORT=%s\n' "$(cw_sh_quote "$CW_E2E_ETCD3_PORT")"
  printf 'CW_E2E_APISIX1_ADMIN_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX1_ADMIN_PORT")"
  printf 'CW_E2E_APISIX2_ADMIN_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX2_ADMIN_PORT")"
  printf 'CW_E2E_APISIX3_ADMIN_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX3_ADMIN_PORT")"
  printf 'CW_E2E_APISIX1_SSL_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX1_SSL_PORT")"
  printf 'CW_E2E_APISIX2_SSL_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX2_SSL_PORT")"
  printf 'CW_E2E_APISIX3_SSL_PORT=%s\n' \
    "$(cw_sh_quote "$CW_E2E_APISIX3_SSL_PORT")"
}

cw_state_load_extra() {
  cw_cluster_defaults
}

cw_manifest_extra() {
  jq -n \
    --arg etcd1 "$CW_E2E_ETCD1_PORT" \
    --arg etcd2 "$CW_E2E_ETCD2_PORT" \
    --arg etcd3 "$CW_E2E_ETCD3_PORT" \
    --arg admin1 "$CW_E2E_APISIX1_ADMIN_PORT" \
    --arg admin2 "$CW_E2E_APISIX2_ADMIN_PORT" \
    --arg admin3 "$CW_E2E_APISIX3_ADMIN_PORT" \
    --arg ssl1 "$CW_E2E_APISIX1_SSL_PORT" \
    --arg ssl2 "$CW_E2E_APISIX2_SSL_PORT" \
    --arg ssl3 "$CW_E2E_APISIX3_SSL_PORT" \
    '{
      cluster: {
        certwarden_services: ["certwarden-a", "certwarden-b", "certwarden-c"],
        etcd_members: ["etcd1", "etcd2", "etcd3"],
        apisix_instances: ["apisix1", "apisix2", "apisix3"],
        etcd_client_ports: [$etcd1, $etcd2, $etcd3],
        apisix_admin_ports: [$admin1, $admin2, $admin3],
        apisix_ssl_ports: [$ssl1, $ssl2, $ssl3],
        shared: {
          etcd_endpoints: "http://etcd1:2379,http://etcd2:2379,http://etcd3:2379",
          lock_key: "/locks/certwarden",
          issued_prefix: "/certwarden/issued",
          ssl_id: "1"
        },
        simulation_note: "single-host Docker Compose simulation; not real three-host proof"
      }
    }'
}

cw_etcdctl() {
  timeout 10s docker compose -p "$CW_E2E_PROJECT" \
    -f "$CW_E2E_COMPOSE_FILE" exec -T etcd1 \
    etcdctl --endpoints=http://127.0.0.1:2379 "$@"
}

cw_etcdctl_member() {
  _cw_etcdctl_member_service=$1
  shift
  timeout 10s docker compose -p "$CW_E2E_PROJECT" \
    -f "$CW_E2E_COMPOSE_FILE" exec -T "$_cw_etcdctl_member_service" \
    etcdctl --endpoints=http://127.0.0.1:2379 "$@"
}

cw_cluster_issued_recorded_at() {
  _cw_cluster_recorded_id=${1:-1}
  _cw_cluster_recorded_json=$(cw_etcdctl get \
    "/certwarden/issued/$_cw_cluster_recorded_id" \
    --print-value-only 2> /dev/null) || return 1
  [ -n "$_cw_cluster_recorded_json" ] || return 1
  printf '%s' "$_cw_cluster_recorded_json" | jq -er '
    if (.recorded_at | type) == "number" then .recorded_at
    else error("recorded_at is unavailable") end
  '
}

cw_cluster_etcd_health_port() {
  curl --silent --fail --connect-timeout 2 --max-time 5 \
    "http://127.0.0.1:$1/health" > /dev/null 2>&1
}

cw_check_etcd() {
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

cw_check_apisix() {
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

cw_cluster_fetch_cert() {
  _cw_cluster_fetch_port=$1
  _cw_cluster_fetch_sni=$2
  _cw_cluster_fetch_out=$3
  (
    CW_E2E_APISIX_SSL_PORT=$_cw_cluster_fetch_port
    export CW_E2E_APISIX_SSL_PORT
    cw_fetch_cert "$_cw_cluster_fetch_sni" "$_cw_cluster_fetch_out"
  )
}

cw_cluster_serving_fingerprint() {
  _cw_cluster_serving_fp_port=$1
  _cw_cluster_serving_fp_sni=$2
  _cw_cluster_serving_fp_out=$3
  cw_cluster_fetch_cert \
    "$_cw_cluster_serving_fp_port" \
    "$_cw_cluster_serving_fp_sni" \
    "$_cw_cluster_serving_fp_out" || return 1
  [ -s "$_cw_cluster_serving_fp_out" ] || return 1
  cw_fingerprint "$_cw_cluster_serving_fp_out"
}

cw_cluster_wait_cert() {
  _cw_cluster_wait_port=$1
  _cw_cluster_wait_sni=$2
  _cw_cluster_wait_out=$3
  (
    CW_E2E_APISIX_SSL_PORT=$_cw_cluster_wait_port
    export CW_E2E_APISIX_SSL_PORT
    cw_wait_cert "$_cw_cluster_wait_sni" "$_cw_cluster_wait_out"
  )
}

cw_cluster_assert_converged() {
  _cw_converged_name=$1
  _cw_converged_sni=$2
  shift 2
  _cw_converged_first=
  for _cw_converged_spec in \
    "1:$CW_E2E_APISIX1_SSL_PORT" \
    "2:$CW_E2E_APISIX2_SSL_PORT" \
    "3:$CW_E2E_APISIX3_SSL_PORT"
  do
    _cw_converged_node=${_cw_converged_spec%%:*}
    _cw_converged_port=${_cw_converged_spec#*:}
    _cw_converged_pem=$CW_E2E_TMP/$_cw_converged_name-apisix$_cw_converged_node.pem
    cw_cluster_wait_cert "$_cw_converged_port" "$_cw_converged_sni" \
      "$_cw_converged_pem" || return 1
    cw_assert_domains "$_cw_converged_pem" "$@" || return 1
    cw_assert_p384 "$_cw_converged_pem" || return 1
    cw_assert_short_lived "$_cw_converged_pem" || return 1
    _cw_converged_fp=$(cw_fingerprint "$_cw_converged_pem") || return 1
    [ -n "$_cw_converged_fp" ] || {
      cw_fail "empty serving Certificate fingerprint on APISIX $_cw_converged_node"
      return 1
    }
    cw_record_cert "$_cw_converged_name-apisix$_cw_converged_node" \
      "$_cw_converged_pem" || return 1
    if [ -z "$_cw_converged_first" ]; then
      _cw_converged_first=$_cw_converged_fp
    elif [ "$_cw_converged_fp" != "$_cw_converged_first" ]; then
      cw_fail "APISIX $_cw_converged_node serves a different Certificate"
      return 1
    fi
  done
}

cw_cluster_assert_empty() {
  _cw_empty_issued=$(cw_etcdctl get --prefix \
    /certwarden/issued --keys-only 2> /dev/null | sed '/^$/d') || return 1
  [ -z "$_cw_empty_issued" ] || {
    cw_fail "issued namespace is not empty before contention"
    return 1
  }
  for _cw_empty_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_empty_code=$(cw_cluster_admin_status_for \
      "$_cw_empty_port" "$CW_E2E_ADMIN_KEY" /apisix/admin/ssls/1)
    [ "$_cw_empty_code" = 404 ] || {
      cw_fail "SSL resource already exists on Admin port $_cw_empty_port"
      return 1
    }
  done
  cw_assert_lock_clear
}

cw_cluster_assert_issued_namespace() {
  _cw_issued_namespace_keys=$(cw_etcdctl get --prefix \
    /certwarden/issued --keys-only 2> /dev/null | sed '/^$/d') || return 1
  [ "$_cw_issued_namespace_keys" = /certwarden/issued/1 ] || {
    cw_fail "expected exactly one issued copy at /certwarden/issued/1"
    return 1
  }
}

cw_cluster_assert_single_ssl() {
  for _cw_single_ssl_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_single_ssl_json=$(cw_cluster_admin_request_for \
      "$_cw_single_ssl_port" "$CW_E2E_ADMIN_KEY" /apisix/admin/ssls) || {
        cw_fail "cannot list SSL resources on Admin port $_cw_single_ssl_port"
        return 1
      }
    printf '%s' "$_cw_single_ssl_json" | jq -e '
      ((.list // []) | length) == 1
      and ((.total // 1) == 1)
      and (((.list[0].value.id // .list[0].id) // "") == "1")
    ' > /dev/null || {
      cw_fail "expected one SSL resource (id 1) on Admin port $_cw_single_ssl_port"
      return 1
    }
  done
}

cw_cluster_record_apisix() {
  _cw_record_apisix_node=$1
  _cw_record_apisix_port=$2
  _cw_record_apisix_id=${3:-1}
  mkdir -p "$CW_E2E_RUN_DIR/apisix"
  if _cw_record_apisix_json=$(cw_cluster_admin_request_for \
    "$_cw_record_apisix_port" "$CW_E2E_ADMIN_KEY" \
    "/apisix/admin/ssls/$_cw_record_apisix_id"); then
    _cw_record_apisix_cert=$(printf '%s' "$_cw_record_apisix_json" |
      jq -r '.value.cert // empty')
    _cw_record_apisix_fp=$(printf '%s' "$_cw_record_apisix_cert" |
      openssl x509 -noout -fingerprint -sha256 2> /dev/null |
      sed 's/^.*=//' || true)
    printf '%s' "$_cw_record_apisix_json" | jq \
      --arg id "$_cw_record_apisix_id" \
      --arg node "$_cw_record_apisix_node" \
      --arg fp "$_cw_record_apisix_fp" \
      '{
        id: (.value.id // $id),
        node: $node,
        snis: (.value.snis // (if .value.sni then [.value.sni] else [] end)),
        status: (.value.status // null),
        cert_sha256: $fp,
        has_private_key: (((.value.key // "") | length) > 0)
      }' > "$CW_E2E_RUN_DIR/apisix/ssl-$_cw_record_apisix_id-$_cw_record_apisix_node.json"
  else
    jq -n --arg id "$_cw_record_apisix_id" \
      --arg node "$_cw_record_apisix_node" \
      '{id: $id, node: $node, present: false}' \
      > "$CW_E2E_RUN_DIR/apisix/ssl-$_cw_record_apisix_id-$_cw_record_apisix_node.json"
  fi
}

cw_cluster_record_etcd() {
  mkdir -p "$CW_E2E_RUN_DIR/etcd"
  for _cw_record_etcd_spec in \
    "etcd1:$CW_E2E_ETCD1_PORT" \
    "etcd2:$CW_E2E_ETCD2_PORT" \
    "etcd3:$CW_E2E_ETCD3_PORT"
  do
    _cw_record_etcd_name=${_cw_record_etcd_spec%%:*}
    _cw_record_etcd_port=${_cw_record_etcd_spec#*:}
    _cw_record_etcd_health=$(curl --silent --show-error \
      "http://127.0.0.1:$_cw_record_etcd_port/health" 2> /dev/null || true)
    if [ -n "$_cw_record_etcd_health" ]; then
      printf '%s' "$_cw_record_etcd_health" | jq . \
        > "$CW_E2E_RUN_DIR/etcd/$_cw_record_etcd_name-health.json" \
        2> /dev/null ||
        printf '%s\n' "$_cw_record_etcd_health" \
          > "$CW_E2E_RUN_DIR/etcd/$_cw_record_etcd_name-health.txt"
    fi
    cw_etcdctl_member "$_cw_record_etcd_name" endpoint status \
      --write-out=json \
      > "$CW_E2E_RUN_DIR/etcd/$_cw_record_etcd_name-status.json" \
      2> /dev/null || true
  done
  cw_cluster_member_list > "$CW_E2E_RUN_DIR/etcd/members.json" \
    2> /dev/null || true
  cw_cluster_endpoint_status > "$CW_E2E_RUN_DIR/etcd/status.json" \
    2> /dev/null || true
}

cw_cluster_record_apisix_all() {
  cw_cluster_record_apisix apisix1 "$CW_E2E_APISIX1_ADMIN_PORT" 1
  cw_cluster_record_apisix apisix2 "$CW_E2E_APISIX2_ADMIN_PORT" 1
  cw_cluster_record_apisix apisix3 "$CW_E2E_APISIX3_ADMIN_PORT" 1
}

cw_up_start() {
  mkdir -p "$CW_E2E_RUN_DIR/up"
  _cw_cluster_up_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_cluster_up_rc=0
  _cw_cluster_up_foreign=$(cw_project_containers)
  if [ -n "$_cw_cluster_up_foreign" ] &&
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
    cw_state_write
    cw_compose build certwarden-a || _cw_cluster_up_rc=$?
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
    cw_manifest_write "$_cw_cluster_up_rc" up || true
    return "$_cw_cluster_up_rc"
  fi
  cw_manifest_write 0 up || true
  return 0
}

cw_doctor_checks() {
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

cw_cluster_cycle() {
  _cw_cluster_cycle_node=$1
  _cw_cluster_cycle_name=$2
  shift 2
  CW_E2E_CERTWARDEN_SERVICE=certwarden-$_cw_cluster_cycle_node
  export CW_E2E_CERTWARDEN_SERVICE
  cw_run_cycle "$_cw_cluster_cycle_name" "$@"
}

cw_feature_cluster_issuance() {
  cw_cluster_cycle a cycle-a-1 || return 1
  cw_assert_no_cloudflare "$CW_E2E_RUN_DIR/cycles/cycle-a-1.log" || return 1
  cw_cluster_assert_converged first alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_issued_copy 1 || return 1
  cw_record_issued 1 || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_assert_lock_clear || return 1
  cw_record_lock
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true
}

cw_feature_cluster_contexts() {
  cw_cluster_fetch_cert "$CW_E2E_APISIX1_SSL_PORT" \
    alpha.certwarden.test "$CW_E2E_TMP/contexts-before.pem" || return 1
  _cw_contexts_before_fp=$(cw_fingerprint \
    "$CW_E2E_TMP/contexts-before.pem") || return 1
  _cw_contexts_before_recorded=$(cw_etcdctl get /certwarden/issued/1 \
    --print-value-only 2> /dev/null | jq -r '.recorded_at // empty') ||
    return 1
  [ -n "$_cw_contexts_before_recorded" ] || {
    cw_fail "issued copy metadata is missing before context Cycles"
    return 1
  }

  cw_cluster_cycle b cycle-b-1 -e RENEW_THRESHOLD_DAYS=0 || return 1
  cw_cluster_cycle c cycle-c-1 -e RENEW_THRESHOLD_DAYS=0 || return 1
  cw_assert_no_cloudflare "$CW_E2E_RUN_DIR/cycles/cycle-b-1.log" || return 1
  cw_assert_no_cloudflare "$CW_E2E_RUN_DIR/cycles/cycle-c-1.log" || return 1
  cw_assert_lock_clear || return 1

  cw_cluster_assert_converged contexts alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  _cw_contexts_after_recorded=$(cw_etcdctl get /certwarden/issued/1 \
    --print-value-only 2> /dev/null | jq -r '.recorded_at // empty') ||
    return 1
  [ "$_cw_contexts_after_recorded" = "$_cw_contexts_before_recorded" ] || {
    cw_fail "non-leader context Cycles rewrote the issued copy"
    return 1
  }
  cw_cluster_fetch_cert "$CW_E2E_APISIX1_SSL_PORT" \
    alpha.certwarden.test "$CW_E2E_TMP/contexts-after.pem" || return 1
  _cw_contexts_after_fp=$(cw_fingerprint \
    "$CW_E2E_TMP/contexts-after.pem") || return 1
  [ "$_cw_contexts_after_fp" = "$_cw_contexts_before_fp" ] || {
    cw_fail "non-leader context Cycles changed the serving Certificate"
    return 1
  }
  cw_record_lock
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true
}

cw_feature_cluster_propagation() {
  cw_cluster_assert_converged propagation alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_assert_issued_copy 1 || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_assert_lock_clear || return 1
  cw_record_lock
  cw_cluster_record_etcd || true
  cw_cluster_record_apisix_all || true
}

cw_feature_all() {
  cw_drive_one contention cw_feature_cluster_contention || return 1
  cw_drive_one keep cw_feature_cluster_keep || return 1
  cw_drive_one contexts cw_feature_cluster_contexts || return 1
  cw_drive_one renewal cw_feature_cluster_renewal || return 1
  cw_drive_one propagation cw_feature_cluster_propagation || return 1
  # PR-safe fault check: one etcd member down keeps quorum 2 and serving.
  # Quorum loss and rolling restart stay in the nightly/manual tier.
  cw_drive_one etcd-one-member-down cw_scenario_etcd_one_member_down ||
    return 1
}

cw_cmd_collect() {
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
  cw_collect_logs || true
  cw_manifest_write 0 collect || true
  return 0
}

cw_cmd_drive() {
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
        cw_drive_one all cw_feature_all || _cw_cluster_drive_rc=$?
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
    cw_cmd_collect || true
  done
  cw_manifest_write "$_cw_cluster_drive_rc" drive || true
  return "$_cw_cluster_drive_rc"
}

# One-shot restart matrix: up, doctor, drive the #23 matrix, collect, down.
# Evidence is preserved by cw_all_exit through cw_cmd_down.
cw_cmd_restart_matrix() {
  CW_E2E_ALL_ACTIVE=1
  CW_E2E_ALL_OWNS=0
  CW_E2E_ALL_COMMAND=restart-matrix
  export CW_E2E_ALL_ACTIVE CW_E2E_ALL_OWNS CW_E2E_ALL_COMMAND
  trap cw_all_exit EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  _cw_restart_matrix_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_restart_matrix_started_epoch=$(date +%s)
  _cw_restart_matrix_rc=0
  cw_cmd_up --new || _cw_restart_matrix_rc=$?
  if [ "$_cw_restart_matrix_rc" -eq 0 ]; then
    cw_doctor || _cw_restart_matrix_rc=$?
  fi
  if [ "$_cw_restart_matrix_rc" -eq 0 ]; then
    cw_cmd_drive restart-matrix || _cw_restart_matrix_rc=$?
  fi
  if [ "${CW_E2E_ALL_OWNS:-0}" = 1 ]; then
    cw_cmd_collect || true
  fi
  _cw_restart_matrix_finished_epoch=$(date +%s)
  if [ -n "${CW_E2E_RUN_DIR:-}" ] && [ -d "$CW_E2E_RUN_DIR" ]; then
    jq -n \
      --arg command restart-matrix \
      --arg started_at "$_cw_restart_matrix_started_at" \
      --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --argjson duration_seconds \
      "$((_cw_restart_matrix_finished_epoch - _cw_restart_matrix_started_epoch))" \
      --argjson timeout_seconds \
      "${CW_E2E_RESTART_MATRIX_TIMEOUT_SECONDS:-1800}" \
      --argjson rc "$_cw_restart_matrix_rc" \
      '{command: $command, started_at: $started_at,
        finished_at: $finished_at,
        duration_seconds: $duration_seconds,
        timeout_seconds: $timeout_seconds,
        result: (if $rc == 0 then "success" else "failure" end),
        rc: $rc}' > "$CW_E2E_RUN_DIR/restart-matrix-run.json"
  fi
  exit "$_cw_restart_matrix_rc"
}

# Nightly/manual full matrix: #18 PR core, #19 failure recovery, #20
# interruption scenarios, #21 quorum matrix, and #23 restart matrix.
cw_cmd_nightly() {
  CW_E2E_ALL_ACTIVE=1
  CW_E2E_ALL_OWNS=0
  CW_E2E_ALL_COMMAND=nightly
  export CW_E2E_ALL_ACTIVE CW_E2E_ALL_OWNS CW_E2E_ALL_COMMAND
  trap cw_all_exit EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  _cw_nightly_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  _cw_nightly_started_epoch=$(date +%s)
  _cw_nightly_include_manual=${CW_E2E_NIGHTLY_INCLUDE_MANUAL:-0}
  case $_cw_nightly_include_manual in
    0 | 1) ;;
    *)
      cw_fail "CW_E2E_NIGHTLY_INCLUDE_MANUAL must be 0 or 1"
      return 2
      ;;
  esac
  _cw_nightly_rc=0
  cw_cmd_up --new || _cw_nightly_rc=$?
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_doctor || _cw_nightly_rc=$?
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_cmd_drive all || _cw_nightly_rc=$?
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_cmd_drive failure-recovery || _cw_nightly_rc=$?
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    if [ "$_cw_nightly_include_manual" = 1 ]; then
      cw_cmd_scenario all || _cw_nightly_rc=$?
    else
      cw_cmd_scenario nightly || _cw_nightly_rc=$?
    fi
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_cmd_drive etcd-quorum-nightly || _cw_nightly_rc=$?
  fi
  if [ "$_cw_nightly_rc" -eq 0 ]; then
    cw_cmd_drive restart-matrix || _cw_nightly_rc=$?
  fi
  if [ "${CW_E2E_ALL_OWNS:-0}" = 1 ]; then
    cw_cmd_collect || true
  fi
  _cw_nightly_finished_epoch=$(date +%s)
  if [ -n "${CW_E2E_RUN_DIR:-}" ] && [ -d "$CW_E2E_RUN_DIR" ]; then
    jq -n \
      --arg command nightly \
      --arg started_at "$_cw_nightly_started_at" \
      --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --argjson duration_seconds \
      "$((_cw_nightly_finished_epoch - _cw_nightly_started_epoch))" \
      --argjson timeout_seconds \
      "${CW_E2E_NIGHTLY_TIMEOUT_SECONDS:-3600}" \
      --argjson manual_scenarios "$_cw_nightly_include_manual" \
      --argjson rc "$_cw_nightly_rc" \
      '{command: $command, started_at: $started_at,
        finished_at: $finished_at,
        duration_seconds: $duration_seconds,
        timeout_seconds: $timeout_seconds,
        manual_scenarios: ($manual_scenarios == 1),
        result: (if $rc == 0 then "success" else "failure" end),
        rc: $rc}' > "$CW_E2E_RUN_DIR/nightly-run.json"
  fi
  exit "$_cw_nightly_rc"
}

cw_cluster_scenario_names() {
  case ${1:-} in
    all)
      jq -r '.scenarios[].name' \
        "$CW_E2E_CLUSTER_DIR/scenarios/metadata.json"
      ;;
    nightly | manual)
      jq -r --arg tier "$1" \
        '.scenarios[] | select(.tier == $tier) | .name' \
        "$CW_E2E_CLUSTER_DIR/scenarios/metadata.json"
      ;;
    *)
      return 2
      ;;
  esac
}

cw_cmd_scenario() {
  if [ "$#" -eq 0 ]; then
    cw_fail "usage: run.sh scenario <name|all|nightly|manual>" || true
    return 2
  fi
  case $1 in
    all | nightly | manual)
      if [ "$#" -ne 1 ]; then
        cw_fail "usage: run.sh scenario <name|all|nightly|manual>" || true
        return 2
      fi
      _cw_scenario_names=$(cw_cluster_scenario_names "$1") || return 2
      ;;
    *)
      _cw_scenario_names=$*
      ;;
  esac
  for _cw_scenario_name in $_cw_scenario_names; do
    case $_cw_scenario_name in
      '' | *[!a-z0-9-]*)
        cw_fail "invalid scenario name $_cw_scenario_name" || true
        return 2
        ;;
    esac
    if [ ! -x "$CW_E2E_CLUSTER_DIR/scenarios/$_cw_scenario_name.sh" ]; then
      cw_fail "unknown scenario $_cw_scenario_name" || true
      return 2
    fi
  done
  if ! cw_run_open; then
    cw_fail "no staged run; call up first"
    return 1
  fi
  if [ "${CW_E2E_STARTED:-0}" != 1 ]; then
    # shellcheck disable=SC2153 # CW_E2E_RUN_ID is assigned by cw_run_open.
    cw_fail "run $CW_E2E_RUN_ID is not up"
    return 1
  fi
  _cw_scenario_rc=0
  for _cw_scenario_name in $_cw_scenario_names; do
    _cw_scenario_rc=0
    "$CW_E2E_CLUSTER_DIR/scenarios/$_cw_scenario_name.sh" ||
      _cw_scenario_rc=$?
    if [ "$_cw_scenario_rc" -ne 0 ]; then
      break
    fi
  done
  return "$_cw_scenario_rc"
}

# Nightly/manual failure scenarios (#19). Loaded after the core harness so
# scenario modules can reuse its staging, Cycle, and evidence primitives.
# Issue #20 entry scripts are executable scenarios, not sourceable modules;
# skip them and the #20 helper files so they never run at source time.
cw_cluster_load_scenarios() {
  _cw_scenario_loaded=
  for _cw_scenario_file in \
    "$CW_E2E_CLUSTER_DIR"/scenarios/common.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/contention.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/renewal.sh \
    "$CW_E2E_CLUSTER_DIR"/scenarios/etcd-quorum.sh
  do
    [ -f "$_cw_scenario_file" ] || continue
    # shellcheck disable=SC1090
    . "$_cw_scenario_file"
    _cw_scenario_loaded="$_cw_scenario_loaded $_cw_scenario_file"
  done
  for _cw_scenario_file in "$CW_E2E_CLUSTER_DIR"/scenarios/*.sh; do
    [ -f "$_cw_scenario_file" ] || continue
    case $_cw_scenario_file in
      */bootstrap.sh | */lib.sh | */flows.sh | \
        */sigterm-active-cycle.sh | */sigkill-lock-lease.sh | \
        */cross-node-deploy-recovery.sh | */pre-issued-failure.sh | \
        */post-apisix-pre-lock-release.sh)
        continue
        ;;
    esac
    case " $_cw_scenario_loaded " in
      *" $_cw_scenario_file "*) continue ;;
    esac
    # shellcheck disable=SC1090
    . "$_cw_scenario_file"
  done
}

cw_cluster_load_scenarios
