#!/bin/sh
# shellcheck disable=SC2153
# serving.sh: extracted from harness.sh.
# Sourced by harness.sh; definitions only.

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

cw_cluster_wait_cert_without() {
  _cw_cluster_wait_without_port=$1
  _cw_cluster_wait_without_sni=$2
  _cw_cluster_wait_without_domain=$3
  _cw_cluster_wait_without_out=$4
  _cw_cluster_wait_without_i=0
  while :; do
    if cw_cluster_fetch_cert \
      "$_cw_cluster_wait_without_port" \
      "$_cw_cluster_wait_without_sni" \
      "$_cw_cluster_wait_without_out" &&
      [ -s "$_cw_cluster_wait_without_out" ] &&
      cw_cert_covers_host \
        "$_cw_cluster_wait_without_out" "$_cw_cluster_wait_without_sni" &&
      ! cw_cert_covers_host \
        "$_cw_cluster_wait_without_out" "$_cw_cluster_wait_without_domain"; then
      return 0
    fi
    _cw_cluster_wait_without_i=$((_cw_cluster_wait_without_i + 1))
    if [ "$_cw_cluster_wait_without_i" -gt 60 ]; then
      cw_fail "no serving Certificate for $_cw_cluster_wait_without_sni without $_cw_cluster_wait_without_domain on port $_cw_cluster_wait_without_port"
      return 1
    fi
    sleep 1
  done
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
    /certwarden/issued --keys-only 2> /dev/null) || {
      cw_fail "could not read the issued namespace"
      return 1
    }
  _cw_empty_issued=$(printf '%s\n' "$_cw_empty_issued" | sed '/^$/d')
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

cw_cluster_assert_ssl_snis() {
  _cw_cluster_snis_id=$1
  shift
  _cw_cluster_snis_expected=$(printf '%s\n' "$@" | jq -R . | jq -s .)
  for _cw_cluster_snis_port in \
    "$CW_E2E_APISIX1_ADMIN_PORT" \
    "$CW_E2E_APISIX2_ADMIN_PORT" \
    "$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_cluster_snis_json=$(cw_cluster_admin_request_for \
      "$_cw_cluster_snis_port" "$CW_E2E_ADMIN_KEY" \
      "/apisix/admin/ssls/$_cw_cluster_snis_id") || return 1
    printf '%s' "$_cw_cluster_snis_json" | jq -e \
      --argjson expected "$_cw_cluster_snis_expected" \
      '.value.snis == $expected' > /dev/null || {
        cw_fail "SSL resource SNIs do not match on Admin port $_cw_cluster_snis_port: $*"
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
