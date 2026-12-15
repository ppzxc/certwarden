#!/bin/sh
# etcd quorum-failure and rolling-restart scenarios.
# Sourced by cluster/harness.sh. Uses only external Compose stop/start/restart
# and read-only etcd, Admin, and serving-Certificate observations.

# Every fault action is timestamped so the evidence shows when quorum changed.
cw_scenario_event() {
  _cw_event_scenario=$1
  _cw_event_action=$2
  _cw_event_detail=${3:-}
  mkdir -p "$CW_E2E_RUN_DIR/scenarios"
  jq -n \
    --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg scenario "$_cw_event_scenario" \
    --arg action "$_cw_event_action" \
    --arg detail "$_cw_event_detail" \
    '{ts: $ts, scenario: $scenario, action: $action, detail: $detail}' \
    >> "$CW_E2E_RUN_DIR/scenarios/events.jsonl"
}

# Bounded etcdctl for fault paths: a member without quorum must not hang the
# scenario. The caller chooses a member that is expected to answer.
cw_scenario_etcdctl_member() {
  _cw_scenario_etcdctl_name=$1
  shift
  timeout 10s docker compose -p "$CW_E2E_PROJECT" \
    -f "$CW_E2E_COMPOSE_FILE" exec -T "$_cw_scenario_etcdctl_name" \
    etcdctl --endpoints=http://127.0.0.1:2379 "$@"
}

cw_cluster_etcdctl_any() {
  for _cw_etcdctl_any_member in etcd1 etcd2 etcd3; do
    if _cw_etcdctl_any_out=$(cw_scenario_etcdctl_member \
      "$_cw_etcdctl_any_member" "$@"); then
      printf '%s\n' "$_cw_etcdctl_any_out"
      return 0
    fi
  done
  return 1
}

# Quorum means all three members are registered, exactly the expected number
# of member health endpoints answer, and every answering member reports the
# same non-zero leader.
cw_cluster_assert_quorum() {
  _cw_assert_quorum_expected=$1
  _cw_assert_quorum_members=$(cw_cluster_etcdctl_any \
    member list --write-out=json 2> /dev/null) || return 1
  printf '%s' "$_cw_assert_quorum_members" | jq -e '
    (.members | length) == 3
    and (([.members[].name] | sort) == ["etcd1", "etcd2", "etcd3"])
  ' > /dev/null 2>&1 || return 1

  _cw_assert_quorum_healthy=0
  _cw_assert_quorum_leaders=
  for _cw_assert_quorum_spec in \
    "etcd1:$CW_E2E_ETCD1_PORT" \
    "etcd2:$CW_E2E_ETCD2_PORT" \
    "etcd3:$CW_E2E_ETCD3_PORT"
  do
    _cw_assert_quorum_name=${_cw_assert_quorum_spec%%:*}
    _cw_assert_quorum_port=${_cw_assert_quorum_spec#*:}
    if cw_cluster_etcd_health_port "$_cw_assert_quorum_port"; then
      _cw_assert_quorum_healthy=$((_cw_assert_quorum_healthy + 1))
      _cw_assert_quorum_status=$(cw_scenario_etcdctl_member \
        "$_cw_assert_quorum_name" endpoint status --write-out=json \
        2> /dev/null) || return 1
      _cw_assert_quorum_leader=$(printf '%s' \
        "$_cw_assert_quorum_status" |
        jq -er '.[0].Status.leader // 0' 2> /dev/null) || return 1
      [ "$_cw_assert_quorum_leader" != 0 ] || return 1
      _cw_assert_quorum_leaders="${_cw_assert_quorum_leaders}${_cw_assert_quorum_leader}
"
    fi
  done
  [ "$_cw_assert_quorum_healthy" -eq "$_cw_assert_quorum_expected" ] ||
    return 1
  _cw_assert_quorum_unique=$(printf '%s' "$_cw_assert_quorum_leaders" |
    sed '/^$/d' | sort -u | wc -l)
  [ "$_cw_assert_quorum_unique" -eq 1 ]
}

# No quorum: no member reports a leader, at most one member health endpoint
# answers, and a linearizable member list cannot complete.
cw_cluster_check_no_quorum() {
  _cw_no_quorum_healthy=0
  for _cw_no_quorum_spec in \
    "etcd1:$CW_E2E_ETCD1_PORT" \
    "etcd2:$CW_E2E_ETCD2_PORT" \
    "etcd3:$CW_E2E_ETCD3_PORT"
  do
    _cw_no_quorum_name=${_cw_no_quorum_spec%%:*}
    _cw_no_quorum_port=${_cw_no_quorum_spec#*:}
    if cw_cluster_etcd_health_port "$_cw_no_quorum_port"; then
      _cw_no_quorum_healthy=$((_cw_no_quorum_healthy + 1))
      _cw_no_quorum_status=$(cw_scenario_etcdctl_member \
        "$_cw_no_quorum_name" endpoint status --write-out=json \
        2> /dev/null) || return 1
      _cw_no_quorum_leader=$(printf '%s' "$_cw_no_quorum_status" |
        jq -er '.[0].Status.leader // 0' 2> /dev/null) || return 1
      [ "$_cw_no_quorum_leader" = 0 ] || return 1
    fi
  done
  [ "$_cw_no_quorum_healthy" -le 1 ] || return 1
  if cw_cluster_etcdctl_any member list --write-out=json \
    > /dev/null 2>&1; then
    return 1
  fi
  return 0
}

cw_cluster_member_stopped() {
  if cw_cluster_etcd_health_port "$1"; then
    return 1
  fi
  return 0
}

cw_scenario_record_quorum() {
  _cw_record_quorum_label=$1
  _cw_record_quorum_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_record_quorum_label
  mkdir -p "$_cw_record_quorum_dir"
  _cw_record_quorum_healthy=0
  _cw_record_quorum_members=
  for _cw_record_quorum_spec in \
    "etcd1:$CW_E2E_ETCD1_PORT" \
    "etcd2:$CW_E2E_ETCD2_PORT" \
    "etcd3:$CW_E2E_ETCD3_PORT"
  do
    _cw_record_quorum_name=${_cw_record_quorum_spec%%:*}
    _cw_record_quorum_port=${_cw_record_quorum_spec#*:}
    if cw_cluster_etcd_health_port "$_cw_record_quorum_port"; then
      _cw_record_quorum_healthy=$((_cw_record_quorum_healthy + 1))
      _cw_record_quorum_status=$(cw_scenario_etcdctl_member \
        "$_cw_record_quorum_name" endpoint status --write-out=json \
        2> /dev/null || true)
      _cw_record_quorum_leader=$(printf '%s' \
        "$_cw_record_quorum_status" |
        jq -r '.[0].Status.leader // 0' 2> /dev/null || printf '0')
      _cw_record_quorum_members="${_cw_record_quorum_members}${_cw_record_quorum_name}=leader:${_cw_record_quorum_leader}
"
    else
      _cw_record_quorum_members="${_cw_record_quorum_members}${_cw_record_quorum_name}=unreachable
"
    fi
  done
  _cw_record_quorum_possible=false
  [ "$_cw_record_quorum_healthy" -ge 2 ] &&
    _cw_record_quorum_possible=true
  jq -n \
    --argjson healthy "$_cw_record_quorum_healthy" \
    --arg quorum_possible "$_cw_record_quorum_possible" \
    --arg members "$_cw_record_quorum_members" \
    '{healthy_members: $healthy,
      quorum_possible: ($quorum_possible == "true"),
      member_status: ($members | split("\n") | map(select(length > 0)))}' \
    > "$_cw_record_quorum_dir/quorum.json"
}

cw_scenario_record_etcd_state() {
  _cw_record_etcd_label=$1
  _cw_record_etcd_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_record_etcd_label
  mkdir -p "$_cw_record_etcd_dir"
  if _cw_record_etcd_members=$(cw_cluster_etcdctl_any \
    member list --write-out=json 2> /dev/null); then
    printf '%s' "$_cw_record_etcd_members" | jq . \
      > "$_cw_record_etcd_dir/members.json" 2> /dev/null ||
      printf '%s\n' "$_cw_record_etcd_members" \
        > "$_cw_record_etcd_dir/members.txt"
  else
    jq -n '{error: "member list unavailable (quorum lost or member down)"}' \
      > "$_cw_record_etcd_dir/members.json"
  fi
  for _cw_record_etcd_spec in \
    "etcd1:$CW_E2E_ETCD1_PORT" \
    "etcd2:$CW_E2E_ETCD2_PORT" \
    "etcd3:$CW_E2E_ETCD3_PORT"
  do
    _cw_record_etcd_name=${_cw_record_etcd_spec%%:*}
    _cw_record_etcd_port=${_cw_record_etcd_spec#*:}
    _cw_record_etcd_health=$(curl --silent --show-error \
      --connect-timeout 2 --max-time 5 \
      "http://127.0.0.1:$_cw_record_etcd_port/health" 2> /dev/null || true)
    if [ -n "$_cw_record_etcd_health" ]; then
      printf '%s' "$_cw_record_etcd_health" | jq . \
        > "$_cw_record_etcd_dir/$_cw_record_etcd_name-health.json" \
        2> /dev/null ||
        printf '%s\n' "$_cw_record_etcd_health" \
          > "$_cw_record_etcd_dir/$_cw_record_etcd_name-health.txt"
    else
      jq -n '{health: "unreachable"}' \
        > "$_cw_record_etcd_dir/$_cw_record_etcd_name-health.json"
    fi
    if _cw_record_etcd_status=$(cw_scenario_etcdctl_member \
      "$_cw_record_etcd_name" endpoint status --write-out=json \
      2> /dev/null); then
      printf '%s' "$_cw_record_etcd_status" | jq . \
        > "$_cw_record_etcd_dir/$_cw_record_etcd_name-status.json" \
        2> /dev/null ||
        printf '%s\n' "$_cw_record_etcd_status" \
          > "$_cw_record_etcd_dir/$_cw_record_etcd_name-status.txt"
    else
      jq -n '{error: "endpoint status unavailable"}' \
        > "$_cw_record_etcd_dir/$_cw_record_etcd_name-status.json"
    fi
  done
  cw_scenario_record_quorum "$_cw_record_etcd_label"
}

cw_scenario_snapshot_issued() {
  _cw_snapshot_issued_label=$1
  _cw_snapshot_issued_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_snapshot_issued_label
  mkdir -p "$_cw_snapshot_issued_dir"
  cw_assert_issued_copy 1 || return 1
  cw_record_issued 1 || return 1
  cp "$CW_E2E_RUN_DIR/issued/1.json" \
    "$_cw_snapshot_issued_dir/issued-1.json"
}

cw_scenario_snapshot_ssl() {
  _cw_snapshot_ssl_label=$1
  _cw_snapshot_ssl_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_snapshot_ssl_label
  mkdir -p "$_cw_snapshot_ssl_dir"
  for _cw_snapshot_ssl_spec in \
    "apisix1:$CW_E2E_APISIX1_ADMIN_PORT" \
    "apisix2:$CW_E2E_APISIX2_ADMIN_PORT" \
    "apisix3:$CW_E2E_APISIX3_ADMIN_PORT"
  do
    _cw_snapshot_ssl_name=${_cw_snapshot_ssl_spec%%:*}
    _cw_snapshot_ssl_port=${_cw_snapshot_ssl_spec#*:}
    _cw_snapshot_ssl_json=$(cw_cluster_admin_request_for \
      "$_cw_snapshot_ssl_port" "$CW_E2E_ADMIN_KEY" \
      /apisix/admin/ssls/1) || return 1
    _cw_snapshot_ssl_cert=$(printf '%s' "$_cw_snapshot_ssl_json" |
      jq -r '.value.cert // empty')
    _cw_snapshot_ssl_fp=$(printf '%s' "$_cw_snapshot_ssl_cert" |
      openssl x509 -noout -fingerprint -sha256 2> /dev/null |
      sed 's/^.*=//' || true)
    printf '%s' "$_cw_snapshot_ssl_json" | jq \
      --arg node "$_cw_snapshot_ssl_name" \
      --arg fp "$_cw_snapshot_ssl_fp" \
      '{id: (.value.id // "1"),
        node: $node,
        update_time: (.value.update_time // null),
        cert_sha256: $fp,
        snis: (.value.snis // (if .value.sni then [.value.sni] else [] end)),
        has_private_key: (((.value.key // "") | length) > 0)}' \
      > "$_cw_snapshot_ssl_dir/ssl-$_cw_snapshot_ssl_name.json"
  done
}

# Count mutating Admin API requests observed in each APISIX access log. The
# quorum-loss scenario snapshots this before the fault and after the failed
# Cycle; a read-only/failing Cycle must not add an APISIX Admin write.
cw_scenario_record_admin_writes() {
  _cw_admin_writes_label=$1
  _cw_admin_writes_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_admin_writes_label
  mkdir -p "$_cw_admin_writes_dir" ||
    return 1
  for _cw_admin_writes_node in apisix1 apisix2 apisix3; do
    mkdir -p "${CW_E2E_TMP:-${TMPDIR:-/tmp}}" || return 1
    _cw_admin_writes_raw=${CW_E2E_TMP:-${TMPDIR:-/tmp}}/admin-writes-$_cw_admin_writes_node.raw
    _cw_admin_writes_log=$_cw_admin_writes_dir/admin-writes-$_cw_admin_writes_node.log
    if ! cw_compose logs --no-color "$_cw_admin_writes_node" \
      > "$_cw_admin_writes_raw" 2> /dev/null; then
      cw_fail "could not read $_cw_admin_writes_node logs for Admin write evidence"
      rm -f "$_cw_admin_writes_raw"
      return 1
    fi
    _cw_admin_writes_san=${CW_E2E_TMP:-${TMPDIR:-/tmp}}/admin-writes-$_cw_admin_writes_node.san
    if ! cw_sanitize_to \
      "scenarios/$_cw_admin_writes_label/admin-writes-$_cw_admin_writes_node.log" \
      "$_cw_admin_writes_san" < "$_cw_admin_writes_raw"; then
      rm -f "$_cw_admin_writes_raw" "$_cw_admin_writes_san" \
        "$_cw_admin_writes_log"
      return 1
    fi
    _cw_admin_writes_grep_rc=0
    grep -E '"(PUT|POST|PATCH|DELETE) /apisix/admin/[^"]* HTTP/[0-9.]+" [0-9]{3}' \
      "$_cw_admin_writes_san" > "$_cw_admin_writes_log" ||
      _cw_admin_writes_grep_rc=$?
    rm -f "$_cw_admin_writes_raw" "$_cw_admin_writes_san"
    case $_cw_admin_writes_grep_rc in
      0 | 1) ;;
      *)
        rm -f "$_cw_admin_writes_log"
        cw_fail "could not filter $_cw_admin_writes_node Admin write evidence"
        return 1
        ;;
    esac
    _cw_admin_writes_count=$(wc -l < "$_cw_admin_writes_log" |
      tr -d '[:space:]')
    jq -n \
      --arg node "$_cw_admin_writes_node" \
      --argjson writes "${_cw_admin_writes_count:-0}" \
      '{node: $node, writes: $writes}' \
      > "$_cw_admin_writes_dir/admin-writes-$_cw_admin_writes_node.json"
  done
}

cw_scenario_assert_admin_writes_unchanged() {
  _cw_admin_before_label=$1
  _cw_admin_after_label=$2
  for _cw_admin_node in apisix1 apisix2 apisix3; do
    _cw_admin_before=$(jq -er '.writes' \
      "$CW_E2E_RUN_DIR/scenarios/$_cw_admin_before_label/admin-writes-$_cw_admin_node.json" \
      2> /dev/null) || return 1
    _cw_admin_after=$(jq -er '.writes' \
      "$CW_E2E_RUN_DIR/scenarios/$_cw_admin_after_label/admin-writes-$_cw_admin_node.json" \
      2> /dev/null) || return 1
    if [ "$_cw_admin_before" != "$_cw_admin_after" ]; then
      cw_fail "$_cw_admin_node Admin write count changed from $_cw_admin_before to $_cw_admin_after"
      return 1
    fi
  done
}

cw_scenario_assert_issued_unchanged() {
  _cw_issued_before_label=$1
  _cw_issued_after_label=$2
  _cw_issued_before_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_issued_before_label
  _cw_issued_after_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_issued_after_label
  for _cw_issued_field in recorded_at fullchain_sha256 key_bytes \
    fullchain_bytes lease
  do
    _cw_issued_before_value=$(jq -r ".$_cw_issued_field" \
      "$_cw_issued_before_dir/issued-1.json" 2> /dev/null) || return 1
    _cw_issued_after_value=$(jq -r ".$_cw_issued_field" \
      "$_cw_issued_after_dir/issued-1.json" 2> /dev/null) || return 1
    if [ "$_cw_issued_before_value" != "$_cw_issued_after_value" ]; then
      cw_fail "issued copy $_cw_issued_field changed while quorum was lost"
      return 1
    fi
  done
}

cw_scenario_assert_ssl_unchanged() {
  _cw_ssl_before_label=$1
  _cw_ssl_after_label=$2
  _cw_ssl_before_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_ssl_before_label
  _cw_ssl_after_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_ssl_after_label
  for _cw_ssl_node in apisix1 apisix2 apisix3; do
    for _cw_ssl_field in id update_time cert_sha256 snis; do
      _cw_ssl_before_value=$(jq -r ".$_cw_ssl_field" \
        "$_cw_ssl_before_dir/ssl-$_cw_ssl_node.json" 2> /dev/null) ||
        return 1
      _cw_ssl_after_value=$(jq -r ".$_cw_ssl_field" \
        "$_cw_ssl_after_dir/ssl-$_cw_ssl_node.json" 2> /dev/null) ||
        return 1
      if [ "$_cw_ssl_before_value" != "$_cw_ssl_after_value" ]; then
        cw_fail "APISIX $_cw_ssl_node SSL $_cw_ssl_field changed without quorum"
        return 1
      fi
    done
  done
}

cw_scenario_assert_serving_fingerprint() {
  _cw_serving_expected=$1
  _cw_serving_label=$2
  _cw_serving_dir=$CW_E2E_RUN_DIR/scenarios/$_cw_serving_label
  mkdir -p "$_cw_serving_dir"
  for _cw_serving_spec in \
    "apisix1:$CW_E2E_APISIX1_SSL_PORT" \
    "apisix2:$CW_E2E_APISIX2_SSL_PORT" \
    "apisix3:$CW_E2E_APISIX3_SSL_PORT"
  do
    _cw_serving_name=${_cw_serving_spec%%:*}
    _cw_serving_port=${_cw_serving_spec#*:}
    _cw_serving_pem=$CW_E2E_TMP/$_cw_serving_label-$_cw_serving_name.pem
    if ! _cw_serving_fp=$(cw_cluster_serving_fingerprint \
      "$_cw_serving_port" alpha.certwarden.test "$_cw_serving_pem") ||
      [ -z "$_cw_serving_fp" ]; then
      cw_fail "$_cw_serving_name stopped serving during the etcd fault"
      return 1
    fi
    printf '%s\n' "$_cw_serving_fp" \
      > "$_cw_serving_dir/$_cw_serving_name.sha256"
    if [ "$_cw_serving_fp" != "$_cw_serving_expected" ]; then
      cw_fail "$_cw_serving_name serving Certificate changed unexpectedly"
      return 1
    fi
    cw_record_cert "$_cw_serving_label-$_cw_serving_name" \
      "$_cw_serving_pem" || return 1
  done
}

cw_cluster_wait_new_fingerprint() {
  _cw_new_fp_sni=$1
  _cw_new_fp_old=$2
  _cw_new_fp_i=0
  while :; do
    _cw_new_fp_first=
    _cw_new_fp_ok=1
    for _cw_new_fp_spec in \
      "apisix1:$CW_E2E_APISIX1_SSL_PORT" \
      "apisix2:$CW_E2E_APISIX2_SSL_PORT" \
      "apisix3:$CW_E2E_APISIX3_SSL_PORT"
    do
      _cw_new_fp_name=${_cw_new_fp_spec%%:*}
      _cw_new_fp_port=${_cw_new_fp_spec#*:}
      _cw_new_fp_value=$(cw_scenario_serving_fingerprint \
        "$_cw_new_fp_port" "$_cw_new_fp_sni")
      if [ -z "$_cw_new_fp_value" ] ||
        [ "$_cw_new_fp_value" = "$_cw_new_fp_old" ]; then
        _cw_new_fp_ok=0
        break
      fi
      if [ -z "$_cw_new_fp_first" ]; then
        _cw_new_fp_first=$_cw_new_fp_value
      elif [ "$_cw_new_fp_value" != "$_cw_new_fp_first" ]; then
        _cw_new_fp_ok=0
        break
      fi
    done
    if [ "$_cw_new_fp_ok" -eq 1 ] && [ -n "$_cw_new_fp_first" ]; then
      printf '%s\n' "$_cw_new_fp_first"
      return 0
    fi
    _cw_new_fp_i=$((_cw_new_fp_i + 1))
    if [ "$_cw_new_fp_i" -gt 60 ]; then
      cw_fail "APISIX serving Certificates did not converge to a new fingerprint"
      return 1
    fi
    sleep 1
  done
}

# The product captures the reconcile action internally, so the log does not
# contain "renew". ACME success is the observable write-required path; callers
# also assert the new issued-copy metadata and serving fingerprint.
cw_scenario_assert_write_required() {
  _cw_write_required_log=$1
  grep -q 'Cert success' "$_cw_write_required_log" || {
    cw_fail "Cycle did not complete ACME issuance on a write-required path"
    return 1
  }
}

cw_scenario_assert_no_acme_write() {
  _cw_no_acme_log=$1
  if grep -Eq \
    'Using CA:|Multi domain=|Adding TXT value|dns_challtestsrv|acme\.sh|Creating domain key|Verifying:|Verification finished|Order status|Downloading cert|Cert success|Installing key|Installing full chain|BEGIN CERTIFICATE' \
    "$_cw_no_acme_log"; then
    cw_fail "Cycle invoked ACME while quorum was lost"
    return 1
  fi
}

cw_scenario_have_baseline() {
  _cw_baseline_issued=$(cw_etcdctl get /certwarden/issued/1 \
    --print-value-only 2> /dev/null) || return 1
  printf '%s' "$_cw_baseline_issued" | jq -e '
    (.key | length) > 0
    and (.fullchain | length) > 0
    and (.recorded_at | type) == "number"
  ' > /dev/null 2>&1 || return 1
  _cw_baseline_first=
  for _cw_baseline_spec in \
    "apisix1:$CW_E2E_APISIX1_SSL_PORT" \
    "apisix2:$CW_E2E_APISIX2_SSL_PORT" \
    "apisix3:$CW_E2E_APISIX3_SSL_PORT"
  do
    _cw_baseline_name=${_cw_baseline_spec%%:*}
    _cw_baseline_port=${_cw_baseline_spec#*:}
    _cw_baseline_pem=$CW_E2E_TMP/baseline-$_cw_baseline_name.pem
    cw_cluster_fetch_cert "$_cw_baseline_port" alpha.certwarden.test \
      "$_cw_baseline_pem" || return 1
    [ -s "$_cw_baseline_pem" ] || return 1
    _cw_baseline_fp=$(cw_fingerprint "$_cw_baseline_pem" 2> /dev/null) ||
      return 1
    if [ -z "$_cw_baseline_first" ]; then
      _cw_baseline_first=$_cw_baseline_fp
    elif [ "$_cw_baseline_fp" != "$_cw_baseline_first" ]; then
      return 1
    fi
  done
  [ -n "$_cw_baseline_first" ]
}

cw_scenario_ensure_baseline() {
  if cw_scenario_have_baseline; then
    return 0
  fi
  cw_log "no shared issued baseline; running cluster issuance first"
  cw_feature_cluster_issuance
}

cw_scenario_baseline_fingerprint() {
  _cw_baseline_fp=$(cw_scenario_serving_fingerprint \
    "$CW_E2E_APISIX1_SSL_PORT" alpha.certwarden.test)
  [ -n "$_cw_baseline_fp" ] || return 1
  printf '%s\n' "$_cw_baseline_fp"
}

# PR-safe: one etcd member down leaves quorum 2. A write-required Cycle must
# renew through ACME and the issued copy, and every APISIX must keep serving.
cw_scenario_etcd_one_member_down() {
  _cw_one_member=${CW_E2E_ONE_DOWN_MEMBER:-etcd3}
  case $_cw_one_member in
    etcd1) _cw_one_port=$CW_E2E_ETCD1_PORT ;;
    etcd2) _cw_one_port=$CW_E2E_ETCD2_PORT ;;
    etcd3) _cw_one_port=$CW_E2E_ETCD3_PORT ;;
    *)
      cw_fail "unknown etcd member $_cw_one_member"; return 1
      ;;
  esac
  cw_scenario_ensure_baseline || return 1
  cw_scenario_event etcd-one-member-down start \
    "stopping $_cw_one_member; quorum must remain 2"

  cw_scenario_record_etcd_state one-member-before
  cw_cluster_assert_quorum 3 || {
    cw_fail "cluster did not start with three healthy etcd members"
    return 1
  }
  _cw_one_before_fp=$(cw_scenario_baseline_fingerprint) || return 1
  cw_scenario_snapshot_issued one-member-before || return 1
  cw_assert_lock_clear || return 1

  cw_scenario_event etcd-one-member-down stop "$_cw_one_member"
  cw_compose stop "$_cw_one_member" || return 1
  cw_wait_for "$_cw_one_member stopped" cw_cluster_member_stopped \
    "$_cw_one_port" || return 1
  cw_cluster_assert_quorum 2 || {
    cw_fail "quorum 2 was not maintained with $_cw_one_member stopped"
    return 1
  }
  cw_scenario_record_etcd_state one-member-degraded
  cw_scenario_assert_serving_fingerprint "$_cw_one_before_fp" \
    one-member-serving-degraded || return 1

  _cw_one_cycle=one-member-cycle-a
  cw_scenario_event etcd-one-member-down cycle \
    "write-required Cycle on certwarden-a"
  cw_cluster_cycle a "$_cw_one_cycle" || return 1
  cw_assert_no_cloudflare "$CW_E2E_RUN_DIR/cycles/$_cw_one_cycle.log" ||
    return 1
  cw_scenario_assert_write_required "$CW_E2E_RUN_DIR/cycles/$_cw_one_cycle.log" ||
    return 1
  _cw_one_after_fp=$(cw_cluster_wait_new_fingerprint \
    alpha.certwarden.test "$_cw_one_before_fp") || return 1
  cw_cluster_assert_converged one-member-degraded alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_scenario_snapshot_issued one-member-after || return 1
  _cw_one_before_recorded=$(jq -r .recorded_at \
    "$CW_E2E_RUN_DIR/scenarios/one-member-before/issued-1.json")
  _cw_one_after_recorded=$(jq -r .recorded_at \
    "$CW_E2E_RUN_DIR/scenarios/one-member-after/issued-1.json")
  [ "$_cw_one_after_recorded" -gt "$_cw_one_before_recorded" ] || {
    cw_fail "write-required Cycle did not record a new issued copy"
    return 1
  }
  cw_assert_lock_clear || return 1
  cw_record_lock

  cw_scenario_event etcd-one-member-down start "$_cw_one_member"
  cw_compose start "$_cw_one_member" || return 1
  cw_wait_for "$_cw_one_member healthy" cw_cluster_etcd_health_port \
    "$_cw_one_port" || return 1
  cw_wait_for "quorum 3 restored" cw_cluster_assert_quorum 3 || return 1
  cw_wait_for "APISIX Admin after etcd restore" cw_check_apisix ||
    return 1
  cw_scenario_record_etcd_state one-member-restored
  cw_scenario_assert_serving_fingerprint "$_cw_one_after_fp" \
    one-member-serving-restored || return 1
  cw_assert_lock_clear || return 1
  cw_scenario_event etcd-one-member-down complete \
    "quorum 2 held; Cycle renewed; all APISIXes served throughout"
}

# Nightly/manual: two etcd members down loses quorum. The Cycle must fail at
# lock acquisition before ACME, issued-copy, or Admin writes, while all three
# APISIXes keep serving the existing Certificate.
cw_scenario_etcd_quorum_loss() {
  _cw_loss_survivor=${CW_E2E_QUORUM_SURVIVOR:-etcd1}
  _cw_loss_stopped=${CW_E2E_QUORUM_STOPPED:-etcd2 etcd3}
  case $_cw_loss_survivor in
    etcd1 | etcd2 | etcd3) ;;
    *)
      cw_fail "unknown etcd survivor $_cw_loss_survivor"; return 1
      ;;
  esac
  cw_scenario_ensure_baseline || return 1
  cw_scenario_event etcd-quorum-loss start \
    "stopping $_cw_loss_stopped; survivor $_cw_loss_survivor"

  cw_scenario_record_etcd_state quorum-loss-before
  cw_cluster_assert_quorum 3 || {
    cw_fail "cluster did not start with three healthy etcd members"
    return 1
  }
  _cw_loss_before_fp=$(cw_scenario_baseline_fingerprint) || return 1
  cw_scenario_snapshot_issued quorum-loss-before || return 1
  cw_scenario_snapshot_ssl quorum-loss-before || return 1
  cw_scenario_record_admin_writes quorum-loss-before || return 1
  cw_assert_lock_clear || return 1

  cw_scenario_event etcd-quorum-loss stop "$_cw_loss_stopped"
  # Word splitting is intentional: the default names two members.
  # shellcheck disable=SC2086
  cw_compose stop $_cw_loss_stopped || return 1
  cw_wait_for "quorum lost" cw_cluster_check_no_quorum || return 1
  cw_scenario_record_etcd_state quorum-loss-degraded
  cw_scenario_assert_serving_fingerprint "$_cw_loss_before_fp" \
    quorum-loss-serving-degraded || return 1

  _cw_loss_cycle=quorum-loss-cycle-b
  _cw_loss_rc=0
  cw_scenario_event etcd-quorum-loss cycle \
    "write-required Cycle on certwarden-b must fail"
  cw_cluster_cycle b "$_cw_loss_cycle" || _cw_loss_rc=$?
  [ "$_cw_loss_rc" -ne 0 ] || {
    cw_fail "Cycle unexpectedly succeeded without etcd quorum"
    return 1
  }
  cw_scenario_assert_no_acme_write \
    "$CW_E2E_RUN_DIR/cycles/$_cw_loss_cycle.log" || return 1
  cw_scenario_assert_serving_fingerprint "$_cw_loss_before_fp" \
    quorum-loss-serving-after-cycle || return 1
  cw_scenario_record_admin_writes quorum-loss-degraded-after-cycle ||
    return 1
  cw_scenario_assert_admin_writes_unchanged quorum-loss-before \
    quorum-loss-degraded-after-cycle || return 1

  cw_scenario_event etcd-quorum-loss start "$_cw_loss_stopped"
  # shellcheck disable=SC2086
  cw_compose start $_cw_loss_stopped || return 1
  for _cw_loss_member in $_cw_loss_stopped; do
    case $_cw_loss_member in
      etcd1) _cw_loss_port=$CW_E2E_ETCD1_PORT ;;
      etcd2) _cw_loss_port=$CW_E2E_ETCD2_PORT ;;
      etcd3) _cw_loss_port=$CW_E2E_ETCD3_PORT ;;
      *)
        cw_fail "unknown etcd member $_cw_loss_member"; return 1
        ;;
    esac
    cw_wait_for "$_cw_loss_member healthy" cw_cluster_etcd_health_port \
      "$_cw_loss_port" || return 1
  done
  cw_wait_for "quorum 3 restored" cw_cluster_assert_quorum 3 || return 1
  cw_wait_for "APISIX Admin after quorum restore" cw_check_apisix ||
    return 1
  cw_scenario_record_etcd_state quorum-loss-restored
  cw_scenario_snapshot_issued quorum-loss-after-restore || return 1
  cw_scenario_snapshot_ssl quorum-loss-after-restore || return 1
  cw_scenario_record_admin_writes quorum-loss-after-restore || return 1
  cw_scenario_assert_issued_unchanged quorum-loss-before \
    quorum-loss-after-restore || return 1
  cw_scenario_assert_ssl_unchanged quorum-loss-before \
    quorum-loss-after-restore || return 1
  cw_scenario_assert_admin_writes_unchanged quorum-loss-before \
    quorum-loss-after-restore || return 1
  cw_assert_lock_clear || return 1
  cw_record_lock

  _cw_loss_recovery_cycle=quorum-loss-recovery-c
  cw_scenario_event etcd-quorum-loss recover \
    "next Cycle on certwarden-c must converge"
  cw_cluster_cycle c "$_cw_loss_recovery_cycle" || return 1
  cw_assert_no_cloudflare \
    "$CW_E2E_RUN_DIR/cycles/$_cw_loss_recovery_cycle.log" || return 1
  cw_scenario_assert_write_required \
    "$CW_E2E_RUN_DIR/cycles/$_cw_loss_recovery_cycle.log" || return 1
  _cw_loss_after_fp=$(cw_cluster_wait_new_fingerprint \
    alpha.certwarden.test "$_cw_loss_before_fp") || return 1
  cw_cluster_assert_converged quorum-loss-recovered alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_scenario_snapshot_issued quorum-loss-recovered || return 1
  _cw_loss_before_recorded=$(jq -r .recorded_at \
    "$CW_E2E_RUN_DIR/scenarios/quorum-loss-before/issued-1.json")
  _cw_loss_after_recorded=$(jq -r .recorded_at \
    "$CW_E2E_RUN_DIR/scenarios/quorum-loss-recovered/issued-1.json")
  [ "$_cw_loss_after_recorded" -gt "$_cw_loss_before_recorded" ] || {
    cw_fail "recovery Cycle did not record a new issued copy"
    return 1
  }
  cw_assert_lock_clear || return 1
  cw_record_lock
  cw_scenario_record_etcd_state quorum-loss-final
  cw_scenario_event etcd-quorum-loss complete \
    "quorum-loss Cycle failed before writes; recovery converged"
}

# Nightly/manual: restart each etcd member one at a time. After every restart
# wait for health/quorum, run a write-required Cycle, and prove all APISIXes
# converge. The final state must share one fingerprint and a clear lock.
cw_scenario_etcd_rolling_restart() {
  cw_scenario_ensure_baseline || return 1
  cw_scenario_event etcd-rolling-restart start \
    "rolling etcd1, etcd2, etcd3 one at a time"
  cw_scenario_record_etcd_state rolling-before
  cw_cluster_assert_quorum 3 || {
    cw_fail "cluster did not start with three healthy etcd members"
    return 1
  }
  _cw_rolling_previous_fp=$(cw_scenario_baseline_fingerprint) || return 1

  for _cw_rolling_spec in \
    "etcd1:$CW_E2E_ETCD1_PORT:a" \
    "etcd2:$CW_E2E_ETCD2_PORT:b" \
    "etcd3:$CW_E2E_ETCD3_PORT:c"
  do
    _cw_rolling_member=${_cw_rolling_spec%%:*}
    _cw_rolling_rest=${_cw_rolling_spec#*:}
    _cw_rolling_port=${_cw_rolling_rest%%:*}
    _cw_rolling_node=${_cw_rolling_rest#*:}
    _cw_rolling_label=rolling-$_cw_rolling_member

    cw_scenario_event etcd-rolling-restart restart "$_cw_rolling_member"
    cw_compose restart "$_cw_rolling_member" || return 1
    cw_wait_for "$_cw_rolling_member healthy" \
      cw_cluster_etcd_health_port "$_cw_rolling_port" || return 1
    cw_wait_for "quorum after $_cw_rolling_member restart" \
      cw_cluster_assert_quorum 3 || return 1
    cw_scenario_record_etcd_state "$_cw_rolling_label"

    _cw_rolling_cycle=rolling-$_cw_rolling_member-cycle
    cw_scenario_event etcd-rolling-restart cycle \
      "write-required Cycle on certwarden-$_cw_rolling_node after $_cw_rolling_member"
    cw_cluster_cycle "$_cw_rolling_node" "$_cw_rolling_cycle" || return 1
    cw_assert_no_cloudflare \
      "$CW_E2E_RUN_DIR/cycles/$_cw_rolling_cycle.log" || return 1
    cw_scenario_assert_write_required \
      "$CW_E2E_RUN_DIR/cycles/$_cw_rolling_cycle.log" || return 1
    _cw_rolling_new_fp=$(cw_cluster_wait_new_fingerprint \
      alpha.certwarden.test "$_cw_rolling_previous_fp") || return 1
    cw_cluster_assert_converged "$_cw_rolling_label" \
      alpha.certwarden.test alpha.certwarden.test \
      beta.certwarden.test || return 1
    cw_scenario_snapshot_issued "$_cw_rolling_label" || return 1
    cw_assert_lock_clear || return 1
    cw_record_lock
    _cw_rolling_previous_fp=$_cw_rolling_new_fp
  done

  cw_cluster_assert_converged rolling-final alpha.certwarden.test \
    alpha.certwarden.test beta.certwarden.test || return 1
  cw_scenario_assert_serving_fingerprint "$_cw_rolling_previous_fp" \
    rolling-serving-final || return 1
  cw_cluster_assert_issued_namespace || return 1
  cw_cluster_assert_single_ssl || return 1
  cw_assert_lock_clear || return 1
  cw_record_lock
  cw_scenario_record_etcd_state rolling-final
  cw_scenario_event etcd-rolling-restart complete \
    "all members restarted; one fingerprint and clear lock"
}

# Nightly/manual entry point for #23's aggregated failure matrix.
cw_scenario_etcd_quorum_nightly() {
  cw_drive_one etcd-quorum-loss cw_scenario_etcd_quorum_loss || return 1
  cw_drive_one etcd-rolling-restart cw_scenario_etcd_rolling_restart ||
    return 1
}
