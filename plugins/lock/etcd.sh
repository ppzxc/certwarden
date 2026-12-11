#!/bin/sh
_cw_etcd_key_from_env() {
  if [ -n "${ETCD_LOCK_KEY:-}" ]; then
    printf '%s' "$ETCD_LOCK_KEY"
  else
    printf '%s' /locks/certwarden
  fi
}

_cw_etcd_reject_key() {
  _cw_etcd_key=$(_cw_etcd_key_from_env)
  case "$_cw_etcd_key" in
    /apisix | /apisix/*)
      return 2
      ;;
  esac
  return 0
}

_cw_etcd_q() {
  _cw_etcd_q_out=$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')
  printf '"%s"' "$_cw_etcd_q_out"
}

_cw_etcd_exec() {
  _cw_etcd_rc=0
  _cw_etcd_out=$(
    timeout 5s etcdctl \
      --endpoints="$ETCD_ENDPOINTS" \
      --dial-timeout=1s \
      --command-timeout=4s \
      --write-out=json \
      "$@"
  ) || _cw_etcd_rc=$?
}

_cw_etcd_revoke_attempt() {
  if [ -z "${_cw_etcd_attempt_lease_hex:-}" ]; then
    return 0
  fi
  timeout 5s etcdctl \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s \
    --write-out=json \
    lease revoke "$_cw_etcd_attempt_lease_hex" > /dev/null 2>&1 || true
}

# Sets _cw_etcd_succeeded to true, false, or empty.
# etcd v3.7.4 JSON omitempty drops a false succeeded flag after a processed txn.
_cw_etcd_note_succeeded() {
  _cw_etcd_succeeded=
  if [ "$_cw_etcd_rc" -ne 0 ]; then
    return 0
  fi
  _cw_etcd_flat=$(printf '%s' "$_cw_etcd_out" | tr -d '[:space:]')
  case "$_cw_etcd_flat" in
    *'"succeeded":true'*)
      _cw_etcd_succeeded=true
      ;;
    *'"succeeded":false'*)
      _cw_etcd_succeeded=false
      ;;
    *'"header":'*)
      _cw_etcd_succeeded=false
      ;;
  esac
}

cw_lock_acquire() {
  if [ -z "${ETCD_ENDPOINTS:-}" ]; then
    return 2
  fi
  _cw_etcd_reject_key || return $?

  _cw_etcd_key=$(_cw_etcd_key_from_env)
  _cw_etcd_host=$(uname -n | tr -c 'A-Za-z0-9._-' '_')
  _cw_etcd_start_id=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
  _cw_etcd_attempt_marker=$(printf '%s %s %s' "$_cw_etcd_host" "$$" "$_cw_etcd_start_id")
  _cw_etcd_attempt_lease_hex=

  _cw_etcd_exec lease grant 1200
  if [ "$_cw_etcd_rc" -ne 0 ]; then
    return 2
  fi
  _cw_etcd_flat=$(printf '%s' "$_cw_etcd_out" | tr -d '[:space:]')
  _cw_etcd_attempt_lease_dec=$(printf '%s\n' "$_cw_etcd_flat" | sed -n 's/.*"ID":\([0-9][0-9]*\).*/\1/p')
  if [ -z "$_cw_etcd_attempt_lease_dec" ]; then
    return 2
  fi
  _cw_etcd_attempt_lease_hex=$(printf '%x' "$_cw_etcd_attempt_lease_dec")

  _cw_etcd_key_q=$(_cw_etcd_q "$_cw_etcd_key")
  _cw_etcd_marker_q=$(_cw_etcd_q "$_cw_etcd_attempt_marker")
  _cw_etcd_rc=0
  _cw_etcd_out=$(
    printf 'mod(%s) = "0"\n\nput %s %s --lease=%s\n\n\n' \
      "$_cw_etcd_key_q" \
      "$_cw_etcd_key" \
      "$_cw_etcd_marker_q" \
      "$_cw_etcd_attempt_lease_hex" |
      timeout 5s etcdctl \
        --endpoints="$ETCD_ENDPOINTS" \
        --dial-timeout=1s \
        --command-timeout=4s \
        --write-out=json \
        txn
  ) || _cw_etcd_rc=$?

  _cw_etcd_note_succeeded

  if [ "$_cw_etcd_succeeded" = false ]; then
    _cw_etcd_revoke_attempt
    return 1
  fi
  if [ "$_cw_etcd_succeeded" != true ]; then
    _cw_etcd_revoke_attempt
    return 2
  fi

  _cw_etcd_lease_hex="$_cw_etcd_attempt_lease_hex"
  _cw_etcd_marker="$_cw_etcd_attempt_marker"
  etcdctl \
    --endpoints="$ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    lease keep-alive "$_cw_etcd_lease_hex" > /dev/null 2>&1 &
  _cw_etcd_keepalive_pid=$!
  return 0
}

cw_lock_release() {
  if [ -z "${_cw_etcd_lease_hex:-}" ]; then
    return 0
  fi
  if [ -z "${ETCD_ENDPOINTS:-}" ]; then
    return 2
  fi
  _cw_etcd_reject_key || return $?

  _cw_etcd_key=$(_cw_etcd_key_from_env)
  _cw_etcd_key_q=$(_cw_etcd_q "$_cw_etcd_key")
  _cw_etcd_marker_q=$(_cw_etcd_q "${_cw_etcd_marker:-}")
  _cw_etcd_rc=0
  _cw_etcd_out=$(
    printf 'value(%s) = %s\n\ndel %s\n\n\n' \
      "$_cw_etcd_key_q" \
      "$_cw_etcd_marker_q" \
      "$_cw_etcd_key" |
      timeout 5s etcdctl \
        --endpoints="$ETCD_ENDPOINTS" \
        --dial-timeout=1s \
        --command-timeout=4s \
        --write-out=json \
        txn
  ) || _cw_etcd_rc=$?

  _cw_etcd_note_succeeded

  _cw_etcd_revoke_rc=0
  _cw_etcd_revoke_out=$(
    timeout 5s etcdctl \
      --endpoints="$ETCD_ENDPOINTS" \
      --dial-timeout=1s \
      --command-timeout=4s \
      --write-out=json \
      lease revoke "$_cw_etcd_lease_hex" 2>&1
  ) || _cw_etcd_revoke_rc=$?
  if [ "$_cw_etcd_revoke_rc" -ne 0 ]; then
    case "$_cw_etcd_revoke_out" in
      *"requested lease not found"*)
        _cw_etcd_revoke_rc=0
        ;;
    esac
  fi

  if [ -n "${_cw_etcd_keepalive_pid:-}" ]; then
    kill "$_cw_etcd_keepalive_pid" 2> /dev/null || true
    wait "$_cw_etcd_keepalive_pid" 2> /dev/null || true
  fi
  _cw_etcd_keepalive_pid=
  _cw_etcd_lease_hex=
  _cw_etcd_marker=

  if [ -z "$_cw_etcd_succeeded" ]; then
    return 2
  fi
  if [ "$_cw_etcd_revoke_rc" -ne 0 ]; then
    return 2
  fi
  return 0
}

cw_lock_hold() {
  if [ -z "${ETCD_ENDPOINTS:-}" ]; then
    return 2
  fi
  _cw_etcd_reject_key || return $?
  if [ -z "${_cw_etcd_keepalive_pid:-}" ]; then
    return 2
  fi
  if ! kill -0 "$_cw_etcd_keepalive_pid" 2> /dev/null; then
    return 2
  fi
  if [ -z "${_cw_etcd_marker:-}" ]; then
    return 2
  fi

  _cw_etcd_key=$(_cw_etcd_key_from_env)
  _cw_etcd_exec get "$_cw_etcd_key"
  if [ "$_cw_etcd_rc" -ne 0 ]; then
    return 2
  fi
  _cw_etcd_b64=$(printf '%s' "$_cw_etcd_out" | tr -d '\n' | sed -n 's/.*"value"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  if [ -z "$_cw_etcd_b64" ]; then
    return 2
  fi
  _cw_etcd_decoded=$(printf '%s' "$_cw_etcd_b64" | base64 -d 2> /dev/null) || return 2
  if [ "$_cw_etcd_decoded" != "$_cw_etcd_marker" ]; then
    return 2
  fi
  return 0
}
