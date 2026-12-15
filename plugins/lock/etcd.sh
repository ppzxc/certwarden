#!/bin/sh
_cw_etcd_key_from_env() {
  if [ -n "${CERTWARDEN_ETCD_LOCK_KEY:-}" ]; then
    printf '%s' "$CERTWARDEN_ETCD_LOCK_KEY"
  else
    printf '%s' /locks/certwarden
  fi
}

_cw_etcd_reject_key() {
  case ${CERTWARDEN_ETCD_LOCK_KEY:-} in
    *'
'*)
      return 2
      ;;
  esac
  _cw_etcd_key=$(_cw_etcd_key_from_env)
  case "$_cw_etcd_key" in
    /apisix | /apisix/* | /certwarden/issued | /certwarden/issued/*)
      return 2
      ;;
    *'
'*)
      return 2
      ;;
  esac
  return 0
}

_cw_etcd_q() {
  _cw_etcd_q_out=$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')
  printf '"%s"' "$_cw_etcd_q_out"
}

_cw_etcd_value_b64() {
  printf '%s' "$1" | tr -d '\n' | sed -n 's/.*"value"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}

# Short calls use a 5s outer limit so a 1s dial plus a 4s command can finish.
# etcdctl 3.7.4 runs txn on context.Background and ignores --command-timeout,
# so txn passes 4s and that outer limit is the command limit.
_cw_etcd_ctl() {
  _cw_etcd_limit=$1
  shift
  timeout "$_cw_etcd_limit" env \
    -u ETCDCTL_USER \
    -u ETCDCTL_PASSWORD \
    -u ETCDCTL_CERT \
    -u ETCDCTL_KEY \
    -u ETCDCTL_AUTH_JWT_TOKEN \
    etcdctl \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s \
    --write-out=json \
    "$@"
}

_cw_etcd_capture() {
  _cw_etcd_limit=$1
  shift
  _cw_etcd_rc=0
  _cw_etcd_out=$(_cw_etcd_ctl "$_cw_etcd_limit" "$@") || _cw_etcd_rc=$?
}

_cw_etcd_txn() {
  _cw_etcd_rc=0
  _cw_etcd_out=$(printf '%s' "$1" | _cw_etcd_ctl 4s txn) || _cw_etcd_rc=$?
}

# A timeout can cut the txn after the server committed it. Revoke is
# best-effort; no keepalive runs on this path, so a leftover lease lasts at
# most 1200s.
_cw_etcd_revoke_attempt() {
  if [ -z "${_cw_etcd_attempt_lease_hex:-}" ]; then
    return 0
  fi
  _cw_etcd_ctl 5s lease revoke "$_cw_etcd_attempt_lease_hex" > /dev/null 2>&1 || true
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
  if [ -z "${CERTWARDEN_ETCD_ENDPOINTS:-}" ]; then
    return 2
  fi
  _cw_etcd_reject_key || return $?

  _cw_etcd_key=$(_cw_etcd_key_from_env)
  _cw_etcd_host=$(uname -n | tr -d '\n' | tr -c 'A-Za-z0-9._-' '_')
  _cw_etcd_start_id=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
  _cw_etcd_attempt_marker=$(printf '%s %s %s' "$_cw_etcd_host" "$$" "$_cw_etcd_start_id")
  _cw_etcd_attempt_lease_hex=

  _cw_etcd_capture 5s lease grant 1200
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
  # The trailing X survives command substitution so the blank lines before it remain.
  _cw_etcd_script=$(
    printf 'mod(%s) = "0"\n\nput %s %s --lease=%s\n\n\nX' \
      "$_cw_etcd_key_q" \
      "$_cw_etcd_key_q" \
      "$_cw_etcd_marker_q" \
      "$_cw_etcd_attempt_lease_hex"
  )
  _cw_etcd_script=${_cw_etcd_script%X}
  _cw_etcd_txn "$_cw_etcd_script"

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
  env \
    -u ETCDCTL_USER \
    -u ETCDCTL_PASSWORD \
    -u ETCDCTL_CERT \
    -u ETCDCTL_KEY \
    -u ETCDCTL_AUTH_JWT_TOKEN \
    etcdctl \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    lease keep-alive "$_cw_etcd_lease_hex" > /dev/null 2>&1 &
  _cw_etcd_keepalive_pid=$!
  _cw_etcd_watchdog_parent_pid=$$
  _cw_etcd_watchdog_keepalive_pid=$_cw_etcd_keepalive_pid
  (
    while kill -0 "$_cw_etcd_watchdog_parent_pid" 2> /dev/null; do
      sleep 1
    done
    kill "$_cw_etcd_watchdog_keepalive_pid" 2> /dev/null || true
  ) &
  _cw_etcd_watchdog_pid=$!
  return 0
}

cw_lock_release() {
  if [ -z "${_cw_etcd_lease_hex:-}" ]; then
    return 0
  fi
  if [ -z "${CERTWARDEN_ETCD_ENDPOINTS:-}" ]; then
    return 2
  fi
  _cw_etcd_reject_key || return $?

  _cw_etcd_key=$(_cw_etcd_key_from_env)
  _cw_etcd_key_q=$(_cw_etcd_q "$_cw_etcd_key")
  _cw_etcd_marker_q=$(_cw_etcd_q "${_cw_etcd_marker:-}")
  _cw_etcd_script=$(
    printf 'value(%s) = %s\n\ndel %s\n\n\nX' \
      "$_cw_etcd_key_q" \
      "$_cw_etcd_marker_q" \
      "$_cw_etcd_key_q"
  )
  _cw_etcd_script=${_cw_etcd_script%X}
  _cw_etcd_txn "$_cw_etcd_script"

  _cw_etcd_note_succeeded

  _cw_etcd_revoke_rc=0
  _cw_etcd_revoke_out=$(_cw_etcd_ctl 5s lease revoke "$_cw_etcd_lease_hex" 2>&1) || _cw_etcd_revoke_rc=$?
  if [ "$_cw_etcd_revoke_rc" -ne 0 ]; then
    case "$_cw_etcd_revoke_out" in
      *"requested lease not found"*)
        _cw_etcd_revoke_rc=0
        ;;
    esac
  fi

  if [ -n "${_cw_etcd_watchdog_pid:-}" ]; then
    kill "$_cw_etcd_watchdog_pid" 2> /dev/null || true
    wait "$_cw_etcd_watchdog_pid" 2> /dev/null || true
  fi
  _cw_etcd_watchdog_pid=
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
  if [ -z "${CERTWARDEN_ETCD_ENDPOINTS:-}" ]; then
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
  _cw_etcd_capture 5s get "$_cw_etcd_key"
  if [ "$_cw_etcd_rc" -ne 0 ]; then
    return 2
  fi
  _cw_etcd_b64=$(_cw_etcd_value_b64 "$_cw_etcd_out")
  if [ -z "$_cw_etcd_b64" ]; then
    return 2
  fi
  _cw_etcd_decoded=$(printf '%s' "$_cw_etcd_b64" | base64 -d 2> /dev/null) || return 2
  if [ "$_cw_etcd_decoded" != "$_cw_etcd_marker" ]; then
    return 2
  fi
  return 0
}

cw_lock_fencing_token() {
  if [ -z "${_cw_etcd_marker:-}" ]; then
    return 2
  fi
  printf '%s\n' "$_cw_etcd_marker"
}
