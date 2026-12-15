#!/bin/sh

cw_test_admin_start() {
  CW_ADMIN_STATE=$(mktemp -d)
  export CW_ADMIN_STATE
  printf '%s' 200 > "$CW_ADMIN_STATE/status"
  printf '%s' '{}' > "$CW_ADMIN_STATE/body"
  printf '%s' 0 > "$CW_ADMIN_STATE/delay"
  : > "$CW_ADMIN_STATE/requests.jsonl"
  python3 "$CERTWARDEN_ROOT/tests/fake_admin.py" "$CW_ADMIN_STATE" \
    > "$CW_ADMIN_STATE/server.log" 2>&1 &
  CW_ADMIN_PID=$!
  _cw_test_admin_i=0
  while [ ! -s "$CW_ADMIN_STATE/port" ]; do
    _cw_test_admin_i=$((_cw_test_admin_i + 1))
    if [ "$_cw_test_admin_i" -gt 100 ] || ! kill -0 "$CW_ADMIN_PID" 2> /dev/null; then
      cat "$CW_ADMIN_STATE/server.log" >&2
      return 1
    fi
    sleep 0.02
  done
  CERTWARDEN_APISIX_ADMIN_URL="http://127.0.0.1:$(cat "$CW_ADMIN_STATE/port")/apisix/admin/ssls/1"
  CERTWARDEN_APISIX_ADMIN_KEY=test-admin-key
  export CERTWARDEN_APISIX_ADMIN_URL CERTWARDEN_APISIX_ADMIN_KEY
}

cw_test_admin_stop() {
  if [ -n "${CW_ADMIN_PID:-}" ]; then
    kill "$CW_ADMIN_PID" 2> /dev/null || true
    wait "$CW_ADMIN_PID" 2> /dev/null || true
  fi
  if [ -n "${CW_ADMIN_STATE:-}" ]; then
    rm -rf "$CW_ADMIN_STATE"
  fi
  CW_ADMIN_PID=
  CW_ADMIN_STATE=
}

cw_test_admin_respond() {
  printf '%s' "$1" > "$CW_ADMIN_STATE/status"
  printf '%s' "$2" > "$CW_ADMIN_STATE/body"
  printf '%s' "${3:-0}" > "$CW_ADMIN_STATE/delay"
}

cw_test_admin_respond_put() {
  printf '%s' "$1" > "$CW_ADMIN_STATE/status_put"
  printf '%s' "$2" > "$CW_ADMIN_STATE/body_put"
  printf '%s' "${3:-0}" > "$CW_ADMIN_STATE/delay_put"
}

cw_test_serving_cert_json() {
  jq -cn --rawfile cert "$CERTWARDEN_ROOT/tests/fixtures/expiry-cert.pem" \
    '{value: {cert: $cert}}'
}

cw_test_admin_respond_serving_cert() {
  cw_test_admin_respond 200 "$(cw_test_serving_cert_json)"
}

cw_test_admin_set_put_hook() {
  printf '%s' "$1" > "$CW_ADMIN_STATE/put_hook"
}

cw_test_admin_requests() {
  cat "$CW_ADMIN_STATE/requests.jsonl"
}

cw_test_admin_put_requests() {
  jq -c 'select(.method == "PUT")' "$CW_ADMIN_STATE/requests.jsonl"
}

cw_test_seed_issued() {
  _cw_test_seed_json=$(jq -cn \
    --arg key "$2" \
    --arg fullchain "$3" \
    --argjson recorded_at "$4" \
    '{key: $key, fullchain: $fullchain, recorded_at: $recorded_at}') || return 2
  etcdctl \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s \
    put "/certwarden/issued/$1" "$_cw_test_seed_json" > /dev/null
}

cw_test_issued_json() {
  etcdctl \
    --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" \
    --dial-timeout=1s \
    --command-timeout=4s \
    get "/certwarden/issued/$1" --print-value-only
}
