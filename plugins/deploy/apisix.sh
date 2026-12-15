#!/bin/sh
_cw_deploy_decimal_normalize() {
  _cw_deploy_decimal_input=$1
  case $_cw_deploy_decimal_input in
    '' | *[!0-9]*) return 2 ;;
  esac
  _cw_deploy_decimal_output=$(printf '%s' "$_cw_deploy_decimal_input" | sed 's/^0*//')
  [ -n "$_cw_deploy_decimal_output" ] || _cw_deploy_decimal_output=0
  printf '%s\n' "$_cw_deploy_decimal_output"
}

_cw_deploy_admin_timeout_value() {
  _cw_deploy_timeout=$(_cw_deploy_decimal_normalize \
    "${CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS:-10}") || return 2
  [ "$_cw_deploy_timeout" -gt 0 ] || return 2
  printf '%s\n' "$_cw_deploy_timeout"
}

# Override in the caller when writes must be fenced by a live lock.
cw_deploy_before_write() {
  return 0
}

_cw_deploy_admin_get() {
  if [ -z "${CERTWARDEN_APISIX_ADMIN_URL:-}" ] || [ -z "${CERTWARDEN_APISIX_ADMIN_KEY:-}" ]; then
    return 2
  fi
  _cw_deploy_admin_timeout=$(_cw_deploy_admin_timeout_value) || return 2
  _cw_deploy_admin_body=$(mktemp) || return 2
  _cw_deploy_admin_code=$(curl --silent --show-error \
    --connect-timeout "$_cw_deploy_admin_timeout" \
    --max-time "$_cw_deploy_admin_timeout" \
    --header "X-API-KEY: $CERTWARDEN_APISIX_ADMIN_KEY" \
    --output "$_cw_deploy_admin_body" \
    --write-out '%{http_code}' \
    "$CERTWARDEN_APISIX_ADMIN_URL" 2> /dev/null) || {
      rm -f "$_cw_deploy_admin_body"
      return 2
    }
  case $_cw_deploy_admin_code in
    200) ;;
    404)
      rm -f "$_cw_deploy_admin_body"
      return 3
      ;;
    *)
      rm -f "$_cw_deploy_admin_body"
      return 2
      ;;
  esac
  cat "$_cw_deploy_admin_body"
  rm -f "$_cw_deploy_admin_body"
}

_cw_deploy_expiry_from_json() {
  _cw_deploy_expiry_cert_file=$(mktemp) || return 2
  if ! printf '%s' "$1" | jq -erj '
    if type == "object"
      and (.value | type) == "object"
      and (.value.cert | type) == "string"
      and (.value.cert | length) > 0
    then .value.cert
    else error("serving Certificate is unavailable")
    end
  ' > "$_cw_deploy_expiry_cert_file" 2> /dev/null; then
    rm -f "$_cw_deploy_expiry_cert_file"
    return 2
  fi
  _cw_deploy_expiry_end=$(openssl x509 \
    -in "$_cw_deploy_expiry_cert_file" \
    -noout \
    -dateopt iso_8601 \
    -enddate 2> /dev/null) || {
      rm -f "$_cw_deploy_expiry_cert_file"
      return 2
    }
  rm -f "$_cw_deploy_expiry_cert_file"
  case $_cw_deploy_expiry_end in
    notAfter=*) ;;
    *) return 2 ;;
  esac
  _cw_deploy_expiry_epoch=$(printf '%s' "${_cw_deploy_expiry_end#notAfter=}" |
    jq -Rr 'sub(" "; "T") | fromdateiso8601 | tostring' 2> /dev/null) ||
    return 2
  [ -n "$_cw_deploy_expiry_epoch" ] || return 2
  _cw_deploy_expiry_epoch=$(_cw_deploy_decimal_normalize \
    "$_cw_deploy_expiry_epoch") || return 2
  printf '%s\n' "$_cw_deploy_expiry_epoch"
}

_cw_now_epoch() {
  date +%s
}

_cw_deploy_ssl_id() {
  _cw_deploy_ssl_url=${CERTWARDEN_APISIX_ADMIN_URL:-}
  case $_cw_deploy_ssl_url in
    '' | *[?#]* | */) return 2 ;;
    */ssls/*) ;;
    *) return 2 ;;
  esac
  _cw_deploy_ssl_id_value=${_cw_deploy_ssl_url##*/ssls/}
  case $_cw_deploy_ssl_id_value in
    '' | *[!A-Za-z0-9._-]*) return 2 ;;
  esac
  printf '%s\n' "$_cw_deploy_ssl_id_value"
}

_cw_deploy_etcd_get() {
  if [ -z "${CERTWARDEN_ETCD_ENDPOINTS:-}" ]; then
    return 2
  fi
  timeout 5s env \
    -u ETCDCTL_USER \
    -u ETCDCTL_PASSWORD \
    -u ETCDCTL_CERT \
    -u ETCDCTL_KEY \
    -u ETCDCTL_AUTH_JWT_TOKEN \
    etcdctl \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s \
    get "$1" --write-out=json 2> /dev/null
}

_cw_deploy_etcd_put() {
  if [ -z "${CERTWARDEN_ETCD_ENDPOINTS:-}" ]; then
    return 2
  fi
  printf '%s' "$2" | timeout 5s env \
    -u ETCDCTL_USER \
    -u ETCDCTL_PASSWORD \
    -u ETCDCTL_CERT \
    -u ETCDCTL_KEY \
    -u ETCDCTL_AUTH_JWT_TOKEN \
    etcdctl \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s \
    put "$1" > /dev/null 2>&1
}

_cw_deploy_etcd_quote() {
  printf '%s' "$1" | jq -Rsa .
}

_cw_deploy_etcd_txn() {
  if [ -z "${CERTWARDEN_ETCD_ENDPOINTS:-}" ]; then
    return 2
  fi
  printf '%s' "$1" | timeout 5s env \
    -u ETCDCTL_USER \
    -u ETCDCTL_PASSWORD \
    -u ETCDCTL_CERT \
    -u ETCDCTL_KEY \
    -u ETCDCTL_AUTH_JWT_TOKEN \
    etcdctl \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s \
    txn --write-out=json 2> /dev/null
}

_cw_deploy_etcd_put_issued() {
  _cw_deploy_issued_put_key=$1
  _cw_deploy_issued_put_json=$2
  _cw_deploy_fencing_key=${3:-}
  _cw_deploy_fencing_token=${4:-}

  if [ -z "$_cw_deploy_fencing_key" ] && [ -z "$_cw_deploy_fencing_token" ]; then
    _cw_deploy_etcd_put \
      "$_cw_deploy_issued_put_key" \
      "$_cw_deploy_issued_put_json"
    return $?
  fi
  if [ -z "$_cw_deploy_fencing_key" ] || [ -z "$_cw_deploy_fencing_token" ]; then
    return 2
  fi

  _cw_deploy_fencing_key_q=$(_cw_deploy_etcd_quote \
    "$_cw_deploy_fencing_key") || return 2
  _cw_deploy_fencing_token_q=$(_cw_deploy_etcd_quote \
    "$_cw_deploy_fencing_token") || return 2
  _cw_deploy_issued_put_key_q=$(_cw_deploy_etcd_quote \
    "$_cw_deploy_issued_put_key") || return 2
  _cw_deploy_issued_put_json_q=$(_cw_deploy_etcd_quote \
    "$_cw_deploy_issued_put_json") || return 2
  _cw_deploy_issued_txn=$(printf \
    'value(%s) = %s\n\nput %s %s\n\n\nX' \
    "$_cw_deploy_fencing_key_q" \
    "$_cw_deploy_fencing_token_q" \
    "$_cw_deploy_issued_put_key_q" \
    "$_cw_deploy_issued_put_json_q") || return 2
  _cw_deploy_issued_txn=${_cw_deploy_issued_txn%X}
  _cw_deploy_issued_txn_out=$(_cw_deploy_etcd_txn \
    "$_cw_deploy_issued_txn") || return 2
  if printf '%s' "$_cw_deploy_issued_txn_out" |
    jq -e '.succeeded == true' > /dev/null 2>&1; then
    return 0
  fi
  return 2
}

_cw_deploy_issued_load() {
  _cw_deploy_issued_id=$(_cw_deploy_ssl_id) || return 2
  _cw_deploy_issued_etcd_json=$(_cw_deploy_etcd_get \
    "/certwarden/issued/$_cw_deploy_issued_id") || return 2
  _cw_deploy_issued_count=$(printf '%s' "$_cw_deploy_issued_etcd_json" | jq -er '
    if type == "object" and (.kvs | type) == "array"
    then .kvs | length
    else 0
    end
  ' 2> /dev/null) || return 2
  case $_cw_deploy_issued_count in
    0) return 1 ;;
    1) ;;
    *) return 2 ;;
  esac
  _cw_deploy_issued_json=$(printf '%s' "$_cw_deploy_issued_etcd_json" | jq -erj '
    if (.kvs[0].value | type) == "string"
    then .kvs[0].value | @base64d
    else ""
    end
  ' 2> /dev/null) || return 2
  return 0
}

_cw_deploy_threshold_seconds() {
  _cw_deploy_threshold_days=$(_cw_deploy_decimal_normalize \
    "${CERTWARDEN_RENEW_THRESHOLD_DAYS:-30}") || return 2
  printf '%s\n' "$((_cw_deploy_threshold_days * 86400))"
}

_cw_deploy_renew_due() {
  _cw_deploy_due_end=$(_cw_deploy_expiry_from_json "$1") || return 2
  _cw_deploy_due_now=$(_cw_now_epoch) || return 2
  _cw_deploy_due_now=$(_cw_deploy_decimal_normalize \
    "$_cw_deploy_due_now") || return 2
  _cw_deploy_due_threshold=$(_cw_deploy_threshold_seconds) || return 2
  [ $((_cw_deploy_due_end - _cw_deploy_due_now)) -le "$_cw_deploy_due_threshold" ]
}

cw_deploy_get_expiry_epoch() {
  _cw_deploy_ssl_id > /dev/null || return 2
  _cw_deploy_expiry_body=$(_cw_deploy_admin_get) || return $?
  _cw_deploy_expiry_from_json "$_cw_deploy_expiry_body"
}

cw_deploy_reconcile() {
  _cw_deploy_threshold_seconds > /dev/null || return 2
  _cw_deploy_sni_json > /dev/null || return 2
  _cw_deploy_ssl_id > /dev/null || return 2
  _cw_deploy_reconcile_rc=0
  _cw_deploy_reconcile_body=$(_cw_deploy_admin_get) || _cw_deploy_reconcile_rc=$?
  _cw_deploy_reconcile_issued_rc=0
  _cw_deploy_issued_load || _cw_deploy_reconcile_issued_rc=$?
  if [ "$_cw_deploy_reconcile_issued_rc" -eq 2 ]; then
    return 2
  fi

  if [ "$_cw_deploy_reconcile_rc" -eq 3 ]; then
    if [ "$_cw_deploy_reconcile_issued_rc" -eq 1 ]; then
      printf '%s\n' issue
      return 0
    fi
    _cw_deploy_issued_deploy || return 2
    printf '%s\n' deployed
    return 0
  fi
  if [ "$_cw_deploy_reconcile_rc" -ne 0 ]; then
    return 2
  fi
  if [ "$_cw_deploy_reconcile_issued_rc" -eq 0 ]; then
    _cw_deploy_issued_validate "$_cw_deploy_issued_json" || return 2
    _cw_deploy_reconcile_recorded=$(_cw_deploy_json_integer_field \
      "$_cw_deploy_issued_json" recorded_at) || return 2
    _cw_deploy_reconcile_update=$(_cw_deploy_update_time_from_json \
      "$_cw_deploy_reconcile_body") || return 2
    _cw_deploy_reconcile_compare_rc=0
    [ "$_cw_deploy_reconcile_recorded" -gt "$_cw_deploy_reconcile_update" ] ||
      _cw_deploy_reconcile_compare_rc=$?
    if [ "$_cw_deploy_reconcile_compare_rc" -gt 1 ]; then
      return 2
    fi
    if [ "$_cw_deploy_reconcile_compare_rc" -eq 0 ]; then
      _cw_deploy_issued_deploy || return 2
      printf '%s\n' deployed
      return 0
    fi
  fi

  _cw_deploy_reconcile_due_rc=0
  _cw_deploy_renew_due "$_cw_deploy_reconcile_body" || _cw_deploy_reconcile_due_rc=$?
  case $_cw_deploy_reconcile_due_rc in
    0)
      printf '%s\n' renew
      return 0
      ;;
    1)
      printf '%s\n' keep
      return 0
      ;;
    *)
      return 2
      ;;
  esac
}

_cw_deploy_json_string_field() {
  _cw_deploy_field_out=$(
    printf '%s' "$1" | jq -erj --arg field "$2" '
      if type == "object" and (.[$field] | type) == "string"
      then .[$field]
      else error("missing string field")
      end
    ' 2> /dev/null
    _cw_deploy_field_rc=$?
    printf X
    exit "$_cw_deploy_field_rc"
  )
  _cw_deploy_field_rc=$?
  if [ "$_cw_deploy_field_rc" -ne 0 ]; then
    return 2
  fi
  _cw_deploy_field_out=${_cw_deploy_field_out%X}
  printf '%s' "$_cw_deploy_field_out"
}

_cw_deploy_issued_validate() {
  printf '%s' "$1" | jq -e '
    type == "object"
    and (.key | type) == "string"
    and (.key | length) > 0
    and (.fullchain | type) == "string"
    and (.fullchain | length) > 0
    and (.recorded_at | type) == "number"
    and (.recorded_at | floor) == .recorded_at
    and .recorded_at >= 0
  ' > /dev/null 2>&1
}

_cw_deploy_json_integer_field() {
  _cw_deploy_integer=$(printf '%s' "$1" | jq -erj --arg field "$2" '
    if type == "object"
      and (.[$field] | type) == "number"
      and ((.[$field] | floor) == .[$field])
      and .[$field] >= 0
    then .[$field] | tostring
    else error("missing integer field")
    end
  ' 2> /dev/null) || return 2
  _cw_deploy_integer=$(_cw_deploy_decimal_normalize \
    "$_cw_deploy_integer") || return 2
  printf '%s\n' "$_cw_deploy_integer"
}

_cw_deploy_update_time_from_json() {
  _cw_deploy_update_time=$(printf '%s' "$1" | jq -erj '
    if type == "object"
      and (.value | type) == "object"
      and (.value.update_time | type) == "number"
      and ((.value.update_time | floor) == .value.update_time)
      and .value.update_time >= 0
    then .value.update_time | tostring
    else error("update_time is unavailable")
    end
  ' 2> /dev/null) || return 2
  _cw_deploy_update_time=$(_cw_deploy_decimal_normalize \
    "$_cw_deploy_update_time") || return 2
  printf '%s\n' "$_cw_deploy_update_time"
}

_cw_deploy_issued_materialize() {
  _cw_deploy_material_dir=$(mktemp -d) || return 2
  _cw_deploy_material_key=$_cw_deploy_material_dir/key
  _cw_deploy_material_fullchain=$_cw_deploy_material_dir/fullchain
  if ! (
    umask 077
    _cw_deploy_json_string_field "$_cw_deploy_issued_json" key > "$_cw_deploy_material_key"
  ); then
    rm -rf "$_cw_deploy_material_dir"
    return 2
  fi
  if ! (
    umask 077
    _cw_deploy_json_string_field "$_cw_deploy_issued_json" fullchain > "$_cw_deploy_material_fullchain"
  ); then
    rm -rf "$_cw_deploy_material_dir"
    return 2
  fi
  return 0
}

_cw_deploy_issued_deploy() {
  _cw_deploy_issued_validate "$_cw_deploy_issued_json" || return 2
  _cw_deploy_issued_materialize || return 2
  _cw_deploy_issued_apply_rc=0
  cw_deploy_apply \
    "$_cw_deploy_material_key" \
    "$_cw_deploy_material_fullchain" || _cw_deploy_issued_apply_rc=$?
  rm -rf "$_cw_deploy_material_dir"
  return "$_cw_deploy_issued_apply_rc"
}

_cw_deploy_sni_json() {
  _cw_deploy_domains=${CERTWARDEN_DOMAINS:-}
  case $_cw_deploy_domains in
    *'
'*) return 2 ;;
  esac
  _cw_deploy_domains_trimmed=$(_cw_list_trim "$_cw_deploy_domains")
  [ -n "$_cw_deploy_domains_trimmed" ] || return 2
  _cw_deploy_domains_json=$(_cw_list_to_json "$_cw_deploy_domains") || return 2

  _cw_deploy_snis=${CERTWARDEN_APISIX_SNIS:-}
  case $_cw_deploy_snis in
    *'
'*) return 2 ;;
  esac
  _cw_deploy_snis_trimmed=$(_cw_list_trim "$_cw_deploy_snis")
  if [ -z "$_cw_deploy_snis_trimmed" ]; then
    printf '%s\n' "$_cw_deploy_domains_json"
    return 0
  fi
  _cw_list_to_json "$_cw_deploy_snis"
}

_cw_deploy_admin_put_json() {
  if [ -z "${CERTWARDEN_APISIX_ADMIN_URL:-}" ] || [ -z "${CERTWARDEN_APISIX_ADMIN_KEY:-}" ]; then
    return 2
  fi
  _cw_deploy_put_timeout=$(_cw_deploy_admin_timeout_value) || return 2
  _cw_deploy_put_body_file=$(mktemp) || return 2
  _cw_deploy_put_response_file=$(mktemp) || {
    rm -f "$_cw_deploy_put_body_file"
    return 2
  }
  if ! (
    umask 077
    printf '%s' "$1" > "$_cw_deploy_put_body_file"
  ); then
    rm -f "$_cw_deploy_put_body_file" "$_cw_deploy_put_response_file"
    return 2
  fi
  _cw_deploy_put_rc=0
  _cw_deploy_put_code=$(curl --silent --show-error \
    --request PUT \
    --connect-timeout "$_cw_deploy_put_timeout" \
    --max-time "$_cw_deploy_put_timeout" \
    --header "X-API-KEY: $CERTWARDEN_APISIX_ADMIN_KEY" \
    --header 'Content-Type: application/json' \
    --data-binary "@$_cw_deploy_put_body_file" \
    --output "$_cw_deploy_put_response_file" \
    --write-out '%{http_code}' \
    "$CERTWARDEN_APISIX_ADMIN_URL" 2> /dev/null) || _cw_deploy_put_rc=$?
  rm -f "$_cw_deploy_put_body_file" "$_cw_deploy_put_response_file"
  if [ "$_cw_deploy_put_rc" -ne 0 ]; then
    return 2
  fi
  case $_cw_deploy_put_code in
    200 | 201 | 204) return 0 ;;
    *) return 2 ;;
  esac
}

cw_deploy_apply() {
  if [ "$#" -ne 2 ] || [ ! -s "$1" ] || [ ! -s "$2" ]; then
    return 2
  fi
  _cw_deploy_ssl_id > /dev/null || return 2
  _cw_deploy_apply_snis=$(_cw_deploy_sni_json) || return 2
  _cw_deploy_apply_body=$(jq -cn \
    --rawfile key "$1" \
    --rawfile cert "$2" \
    --argjson snis "$_cw_deploy_apply_snis" \
    '{cert: $cert, key: $key, snis: $snis}' 2> /dev/null) || return 2
  cw_deploy_before_write || return 2
  _cw_deploy_admin_put_json "$_cw_deploy_apply_body"
}

cw_deploy_publish() {
  case $# in
    2 | 4) ;;
    *) return 2 ;;
  esac
  if [ ! -s "$1" ] || [ ! -s "$2" ]; then
    return 2
  fi
  if [ "$#" -eq 4 ] && { [ -z "$3" ] || [ -z "$4" ]; }; then
    return 2
  fi
  if [ -z "${CERTWARDEN_APISIX_ADMIN_URL:-}" ] || [ -z "${CERTWARDEN_APISIX_ADMIN_KEY:-}" ]; then
    return 2
  fi
  _cw_deploy_admin_timeout_value > /dev/null || return 2
  _cw_deploy_sni_json > /dev/null || return 2
  _cw_deploy_publish_id=$(_cw_deploy_ssl_id) || return 2
  _cw_deploy_publish_now=$(_cw_now_epoch) || return 2
  _cw_deploy_publish_now=$(_cw_deploy_decimal_normalize \
    "$_cw_deploy_publish_now") || return 2
  _cw_deploy_publish_json=$(jq -cn \
    --rawfile key "$1" \
    --rawfile fullchain "$2" \
    --argjson recorded_at "$_cw_deploy_publish_now" \
    '{key: $key, fullchain: $fullchain, recorded_at: $recorded_at}' 2> /dev/null) || return 2
  _cw_deploy_etcd_put_issued \
    "/certwarden/issued/$_cw_deploy_publish_id" \
    "$_cw_deploy_publish_json" \
    "${3:-}" \
    "${4:-}" || return 2
  cw_deploy_apply "$1" "$2"
}
