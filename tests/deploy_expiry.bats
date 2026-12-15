#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  unset CERTWARDEN_ETCD_LOCK_KEY
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/lock_etcd.sh"
  cw_test_etcd_start 23793 23893
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/tests/deploy_admin.sh"
  cw_test_admin_start
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/lib/common.sh"
  # shellcheck disable=SC1091
  . "$CERTWARDEN_ROOT/plugins/deploy/apisix.sh"
  CERTWARDEN_DOMAINS=example.com
  CERTWARDEN_RENEW_THRESHOLD_DAYS=30
  CERTWARDEN_APISIX_SNIS=
  export CERTWARDEN_DOMAINS CERTWARDEN_RENEW_THRESHOLD_DAYS CERTWARDEN_APISIX_SNIS
}

teardown() {
  cw_test_admin_stop
  cw_test_etcd_stop
}

@test "expiry: a valid SSL resource prints the serving Certificate notAfter epoch" {
  cw_test_admin_respond_serving_cert
  run cw_deploy_get_expiry_epoch
  [ "$status" -eq 0 ]
  [ "$output" = "1924991999" ]
}

@test "expiry: invalid Admin timeout is result 2 with no timestamp" {
  cw_test_admin_respond_serving_cert
  for timeout in 0 -1 abc 1.5 00; do
    CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS=$timeout
    export CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS
    run cw_deploy_get_expiry_epoch
    [ "$status" -eq 2 ]
    [ -z "$output" ]
  done
}

@test "reconcile: remaining life equal to the threshold is renew" {
  _cw_now_epoch() { printf '%s\n' 1922399999; }
  cw_test_admin_respond_serving_cert
  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "renew" ]
}

@test "reconcile: remaining life above the threshold is keep" {
  _cw_now_epoch() { printf '%s\n' 1922399998; }
  cw_test_admin_respond_serving_cert
  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "keep" ]
}

@test "reconcile: empty threshold uses thirty days" {
  _cw_now_epoch() { printf '%s\n' 1922399999; }
  CERTWARDEN_RENEW_THRESHOLD_DAYS=
  export CERTWARDEN_RENEW_THRESHOLD_DAYS
  cw_test_admin_respond_serving_cert
  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "renew" ]
}

@test "reconcile: invalid threshold is result 2 and calls no Admin endpoint" {
  for threshold in abc -1 1.5 ' 3' '3 '; do
    CERTWARDEN_RENEW_THRESHOLD_DAYS=$threshold
    export CERTWARDEN_RENEW_THRESHOLD_DAYS
    run cw_deploy_reconcile
    [ "$status" -eq 2 ]
    [ -z "$output" ]
  done
  [ ! -s "$CW_ADMIN_STATE/requests.jsonl" ]
}

@test "reconcile: zero threshold renews only at or after certificate expiry" {
  CERTWARDEN_RENEW_THRESHOLD_DAYS=0
  export CERTWARDEN_RENEW_THRESHOLD_DAYS

  _cw_now_epoch() { printf '%s\n' 1924991999; }
  cw_test_admin_respond_serving_cert
  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "renew" ]

  _cw_now_epoch() { printf '%s\n' 1924991998; }
  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "keep" ]
}

@test "reconcile: keep path is safe when the caller enables set -e" {
  cw_test_admin_respond_serving_cert
  run sh -c '
    set -eu
    . "$CERTWARDEN_ROOT/lib/common.sh"
    . "$CERTWARDEN_ROOT/plugins/deploy/apisix.sh"
    _cw_now_epoch() { printf "%s\n" 1922399998; }
    cw_deploy_reconcile
  '
  [ "$status" -eq 0 ]
  [ "$output" = "keep" ]
}

@test "reconcile: missing SSL resource without an issued copy is issue" {
  cw_test_admin_respond 404 '{"error":"missing"}'
  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "issue" ]
}

@test "reconcile: Admin 5xx is result 2 with no stdout" {
  cw_test_admin_respond 500 '{"error":"unavailable"}'
  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "reconcile: malformed Admin JSON is result 2 with no stdout" {
  cw_test_admin_respond 200 '{"value":'
  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "reconcile: malformed serving Certificate is result 2 with no stdout" {
  cw_test_admin_respond 200 '{"value":{"cert":"not a certificate"}}'
  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "reconcile: missing Admin key is result 2" {
  unset CERTWARDEN_APISIX_ADMIN_KEY
  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "reconcile: Admin timeout is result 2 with no stdout" {
  CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS=1
  export CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS
  cw_test_admin_respond 200 "$(cw_test_serving_cert_json)" 2
  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "reconcile: 404 with an issued copy deploys only that copy" {
  key=$'-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\ncert\n-----END CERTIFICATE-----\n'
  cw_test_seed_issued 1 "$key" "$fullchain" 100
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 200 '{"value":{}}'
  issued_before=$(cw_test_issued_json 1)

  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "deployed" ]
  [ "$(cw_test_issued_json 1)" = "$issued_before" ]

  put=$(cw_test_admin_put_requests)
  [ "$(printf '%s' "$put" | jq -r '.api_key')" = "test-admin-key" ]
  printf '%s' "$put" | jq -e --arg key "$key" --arg cert "$fullchain" \
    '.body | fromjson | .key == $key and .cert == $cert and .snis == ["example.com"]' > /dev/null
}

@test "reconcile: a newer issued copy deploys before certificate expiry is judged" {
  key=$'-----BEGIN PRIVATE KEY-----\nnew-key\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\nnew-cert\n-----END CERTIFICATE-----\n'
  cw_test_seed_issued 1 "$key" "$fullchain" 101
  cw_test_admin_respond 200 '{"value":{"cert":"bad","update_time":100}}'
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "deployed" ]

  put=$(cw_test_admin_put_requests)
  printf '%s' "$put" | jq -e --arg key "$key" --arg cert "$fullchain" \
    '.body | fromjson | .key == $key and .cert == $cert' > /dev/null
}

@test "reconcile: an older issued copy does not overwrite the SSL resource" {
  key=$'-----BEGIN PRIVATE KEY-----\nold-key\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\nold-cert\n-----END CERTIFICATE-----\n'
  cw_test_seed_issued 1 "$key" "$fullchain" 99
  _cw_now_epoch() { printf '%s\n' 1922399998; }
  cw_test_admin_respond 200 "$(cw_test_serving_cert_json | jq -c '.value.update_time = 100')"
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "keep" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "reconcile: equal reflection times are not deployment-only" {
  key=$'-----BEGIN PRIVATE KEY-----\nold-key\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\nold-cert\n-----END CERTIFICATE-----\n'
  cw_test_seed_issued 1 "$key" "$fullchain" 100
  _cw_now_epoch() { printf '%s\n' 1922399998; }
  cw_test_admin_respond 200 "$(cw_test_serving_cert_json | jq -c '.value.update_time = 100')"
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "keep" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "reconcile: an older issued copy returns to certificate expiry renewal" {
  key=$'-----BEGIN PRIVATE KEY-----\nold-key\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\nold-cert\n-----END CERTIFICATE-----\n'
  cw_test_seed_issued 1 "$key" "$fullchain" 99
  _cw_now_epoch() { printf '%s\n' 1922399999; }
  cw_test_admin_respond 200 "$(cw_test_serving_cert_json | jq -c '.value.update_time = 100')"

  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "renew" ]
}

@test "reconcile: an issued copy with missing update_time is result 2" {
  key=$'-----BEGIN PRIVATE KEY-----\nkey\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\ncert\n-----END CERTIFICATE-----\n'
  cw_test_seed_issued 1 "$key" "$fullchain" 100
  cw_test_admin_respond_serving_cert
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "reconcile: a malformed issued copy is result 2 with no PUT" {
  etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" --dial-timeout=1s --command-timeout=4s \
    put /certwarden/issued/1 '{"key":"bad"}' > /dev/null
  cw_test_admin_respond 200 "$(cw_test_serving_cert_json | jq -c '.value.update_time = 100')"
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "reconcile: an empty issued value is corrupt, not absent" {
  etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" --dial-timeout=1s --command-timeout=4s \
    put /certwarden/issued/1 '' > /dev/null
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "publish: writes the issued copy before the SSL resource PUT" {
  key=$'-----BEGIN PRIVATE KEY-----\npublish-key\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\npublish-cert\n-----END CERTIFICATE-----\n'
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s' "$key" > "$key_file"
  printf '%s' "$fullchain" > "$fullchain_file"
  _cw_now_epoch() { printf '%s\n' 1760000123; }
  cw_test_admin_respond_put 200 '{"value":{}}'
  cw_test_admin_set_put_hook '
    if [ -n "$(etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" --dial-timeout=1s --command-timeout=4s get /certwarden/issued/1 --print-value-only 2>/dev/null)" ]; then
      printf yes > "$CW_ADMIN_STATE/put_saw_issued"
    fi
  '

  run cw_deploy_publish "$key_file" "$fullchain_file"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -f "$CW_ADMIN_STATE/put_saw_issued" ]

  issued_meta=$(_cw_test_get_json /certwarden/issued/1)
  printf '%s' "$issued_meta" | jq -e '(.kvs[0].lease // 0) == 0' > /dev/null
  issued=$(cw_test_issued_json 1)
  printf '%s' "$issued" | jq -e --arg key "$key" --arg cert "$fullchain" \
    '.key == $key and .fullchain == $cert and .recorded_at == 1760000123' > /dev/null

  put=$(cw_test_admin_put_requests)
  printf '%s' "$put" | jq -e --arg key "$key" --arg cert "$fullchain" \
    '.body | fromjson | .key == $key and .cert == $cert and .snis == ["example.com"]' > /dev/null
  [ "$(cw_test_admin_requests | jq -s 'length')" -eq 1 ]
}

@test "publish: issued-copy write failure makes no Admin request" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  CERTWARDEN_ETCD_ENDPOINTS=http://127.0.0.1:1
  export CERTWARDEN_ETCD_ENDPOINTS

  run cw_deploy_publish "$key_file" "$fullchain_file"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_requests)" ]
}

@test "publish: PUT failure leaves the issued copy for retry" {
  key=$'-----BEGIN PRIVATE KEY-----\nretry-key\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\nretry-cert\n-----END CERTIFICATE-----\n'
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s' "$key" > "$key_file"
  printf '%s' "$fullchain" > "$fullchain_file"
  _cw_now_epoch() { printf '%s\n' 1760000124; }
  cw_test_admin_respond_put 500 '{"error":"failed"}'

  run cw_deploy_publish "$key_file" "$fullchain_file"
  [ "$status" -eq 2 ]
  [ -z "$output" ]

  issued=$(cw_test_issued_json 1)
  printf '%s' "$issued" | jq -e --arg key "$key" --arg cert "$fullchain" \
    '.key == $key and .fullchain == $cert and .recorded_at == 1760000124' > /dev/null
}

@test "apply: explicit SNI trims, deduplicates, and replaces the Domain set" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  CERTWARDEN_DOMAINS=example.com,www.example.com
  CERTWARDEN_APISIX_SNIS=' www.example.com , api.example.com , www.example.com '
  export CERTWARDEN_DOMAINS CERTWARDEN_APISIX_SNIS
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_apply "$key_file" "$fullchain_file"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  put=$(cw_test_admin_put_requests)
  printf '%s' "$put" | jq -e \
    '.body | fromjson | .snis == ["www.example.com","api.example.com"]' > /dev/null
}

@test "apply: whitespace-only SNI uses all unique Domain set names" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  CERTWARDEN_DOMAINS='example.com, www.example.com,example.com'
  CERTWARDEN_APISIX_SNIS='   '
  export CERTWARDEN_DOMAINS CERTWARDEN_APISIX_SNIS
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_apply "$key_file" "$fullchain_file"
  [ "$status" -eq 0 ]

  put=$(cw_test_admin_put_requests)
  printf '%s' "$put" | jq -e \
    '.body | fromjson | .snis == ["example.com","www.example.com"]' > /dev/null
}

@test "apply: malformed explicit SNI does not fall back to the Domain set" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  CERTWARDEN_DOMAINS=example.com
  CERTWARDEN_APISIX_SNIS=',,'
  export CERTWARDEN_DOMAINS CERTWARDEN_APISIX_SNIS

  run cw_deploy_apply "$key_file" "$fullchain_file"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_requests)" ]
}

@test "apply: empty Domain set fails even with explicit SNI" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  CERTWARDEN_DOMAINS=
  CERTWARDEN_APISIX_SNIS=example.com
  export CERTWARDEN_DOMAINS CERTWARDEN_APISIX_SNIS

  run cw_deploy_apply "$key_file" "$fullchain_file"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_requests)" ]
}

@test "apply: malformed Domain set is result 2" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  CERTWARDEN_DOMAINS='example.com,,api.example.com'
  CERTWARDEN_APISIX_SNIS=
  export CERTWARDEN_DOMAINS CERTWARDEN_APISIX_SNIS

  run cw_deploy_apply "$key_file" "$fullchain_file"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_requests)" ]
}

@test "apply: only 200, 201, and 204 are successful PUT statuses" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"

  for code in 200 201 204; do
    cw_test_admin_respond_put "$code" '{}'
    run cw_deploy_apply "$key_file" "$fullchain_file"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  for code in 300 400 500; do
    cw_test_admin_respond_put "$code" '{}'
    run cw_deploy_apply "$key_file" "$fullchain_file"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
  done
}

@test "apply: missing Admin URL or key is result 2" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  cw_test_admin_respond_put 200 '{"value":{}}'

  unset CERTWARDEN_APISIX_ADMIN_URL
  run cw_deploy_apply "$key_file" "$fullchain_file"
  [ "$status" -eq 2 ]
  [ -z "$output" ]

  CERTWARDEN_APISIX_ADMIN_URL="http://127.0.0.1:$(cat "$CW_ADMIN_STATE/port")/apisix/admin/ssls/1"
  export CERTWARDEN_APISIX_ADMIN_URL
  unset CERTWARDEN_APISIX_ADMIN_KEY
  run cw_deploy_apply "$key_file" "$fullchain_file"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_requests)" ]
}

@test "expiry: 404 is result 3 with no timestamp" {
  cw_test_admin_respond 404 '{"error":"missing"}'
  run cw_deploy_get_expiry_epoch
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "expiry: 5xx, malformed JSON, and malformed Certificate are result 2" {
  cw_test_admin_respond 500 '{"error":"unavailable"}'
  run cw_deploy_get_expiry_epoch
  [ "$status" -eq 2 ]
  [ -z "$output" ]

  cw_test_admin_respond 200 '{"value":'
  run cw_deploy_get_expiry_epoch
  [ "$status" -eq 2 ]
  [ -z "$output" ]

  cw_test_admin_respond 200 '{"value":{"cert":"not a certificate"}}'
  run cw_deploy_get_expiry_epoch
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "publish: malformed Admin object URLs are rejected before any write" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  base="http://127.0.0.1:$(cat "$CW_ADMIN_STATE/port")/apisix/admin/ssls/1"

  for url in "$base/" "$base?query=1" "$base#fragment" \
    "${base%/1}/" "${base%/1}/bad/id"; do
    CERTWARDEN_APISIX_ADMIN_URL=$url
    export CERTWARDEN_APISIX_ADMIN_URL
    run cw_deploy_publish "$key_file" "$fullchain_file"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
  done
  [ -z "$(cw_test_admin_requests)" ]
  [ -z "$(cw_test_issued_json 1)" ]
}

@test "reconcile: Admin failure with an issued copy changes nothing" {
  key=$'-----BEGIN PRIVATE KEY-----\nkey\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\ncert\n-----END CERTIFICATE-----\n'
  cw_test_seed_issued 1 "$key" "$fullchain" 100
  cw_test_admin_respond 500 '{"error":"unavailable"}'
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "reconcile: invalid SNI configuration blocks the initial-issuance action" {
  CERTWARDEN_APISIX_SNIS=',,'
  export CERTWARDEN_APISIX_SNIS
  cw_test_admin_respond 404 '{"error":"missing"}'

  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_requests)" ]
}

@test "reconcile: etcd read failure is result 2 with no PUT" {
  CERTWARDEN_ETCD_ENDPOINTS=http://127.0.0.1:1
  export CERTWARDEN_ETCD_ENDPOINTS
  cw_test_admin_respond 404 '{"error":"missing"}'
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "expiry: Admin object URL validation applies to direct reads" {
  base="http://127.0.0.1:$(cat "$CW_ADMIN_STATE/port")/apisix/admin/ssls/1"
  cw_test_admin_respond_serving_cert

  for url in "$base/" "$base?query=1" "$base#fragment" \
    "${base%/1}/" "${base%/1}/bad/id"; do
    CERTWARDEN_APISIX_ADMIN_URL=$url
    export CERTWARDEN_APISIX_ADMIN_URL
    run cw_deploy_get_expiry_epoch
    [ "$status" -eq 2 ]
    [ -z "$output" ]
  done
}

@test "apply: Admin object URL validation rejects invalid SSL object URLs" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  base="http://127.0.0.1:$(cat "$CW_ADMIN_STATE/port")/apisix/admin/ssls/1"
  cw_test_admin_respond_put 200 '{"value":{}}'

  for url in "$base/" "$base?query=1" "$base#fragment" \
    "${base%/1}/" "${base%/1}/bad/id"; do
    CERTWARDEN_APISIX_ADMIN_URL=$url
    export CERTWARDEN_APISIX_ADMIN_URL
    run cw_deploy_apply "$key_file" "$fullchain_file"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
  done
  [ -z "$(cw_test_admin_requests)" ]
}

@test "expiry: direct read rejects a redirect status" {
  cw_test_admin_respond 302 "$(cw_test_serving_cert_json)"
  run cw_deploy_get_expiry_epoch
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "expiry: direct read times out with no timestamp" {
  CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS=1
  export CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS
  cw_test_admin_respond 200 "$(cw_test_serving_cert_json)" 2
  run cw_deploy_get_expiry_epoch
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "expiry: missing serving Certificate is result 2" {
  cw_test_admin_respond 200 '{"value":{}}'
  run cw_deploy_get_expiry_epoch
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "reconcile: invalid threshold blocks a newer-issued-copy deployment" {
  key=$'-----BEGIN PRIVATE KEY-----\nkey\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\ncert\n-----END CERTIFICATE-----\n'
  cw_test_seed_issued 1 "$key" "$fullchain" 200
  cw_test_admin_respond 200 "$(cw_test_serving_cert_json | jq -c '.value.update_time = 100')"
  cw_test_admin_respond_put 200 '{"value":{}}'
  CERTWARDEN_RENEW_THRESHOLD_DAYS=abc
  export CERTWARDEN_RENEW_THRESHOLD_DAYS

  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_requests)" ]
}

@test "reconcile: unset threshold defaults to thirty days" {
  unset CERTWARDEN_RENEW_THRESHOLD_DAYS
  _cw_now_epoch() { printf '%s\n' 1922399999; }
  cw_test_admin_respond_serving_cert

  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "renew" ]
}

@test "reconcile: local certificate state does not affect the decision" {
  LE_CONFIG_HOME=/dev/null
  export LE_CONFIG_HOME
  _cw_now_epoch() { printf '%s\n' 1922399998; }
  cw_test_admin_respond_serving_cert

  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "keep" ]
}

@test "reconcile: syntactically invalid issued JSON is result 2" {
  etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" --dial-timeout=1s --command-timeout=4s \
    put /certwarden/issued/1 'not-json' > /dev/null
  cw_test_admin_respond 200 "$(cw_test_serving_cert_json | jq -c '.value.update_time = 100')"
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_reconcile
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "reconcile: non-integer and wrong-type update_time are result 2" {
  key=$'-----BEGIN PRIVATE KEY-----\nkey\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\ncert\n-----END CERTIFICATE-----\n'
  cw_test_seed_issued 1 "$key" "$fullchain" 100
  cw_test_admin_respond_put 200 '{"value":{}}'

  for update_time in '"100"' '100.5' 'null'; do
    cw_test_admin_respond 200 \
      "$(cw_test_serving_cert_json | jq -c --argjson update_time "$update_time" \
        '.value.update_time = $update_time')"
    run cw_deploy_reconcile
    [ "$status" -eq 2 ]
    [ -z "$output" ]
  done
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "reconcile: decimal thresholds with leading zeros are not octal" {
  CERTWARDEN_RENEW_THRESHOLD_DAYS=010
  export CERTWARDEN_RENEW_THRESHOLD_DAYS
  _cw_now_epoch() { printf '%s\n' 1924127999; }
  cw_test_admin_respond_serving_cert
  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "renew" ]

  CERTWARDEN_RENEW_THRESHOLD_DAYS=008
  export CERTWARDEN_RENEW_THRESHOLD_DAYS
  _cw_now_epoch() { printf '%s\n' 1924300799; }
  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "renew" ]

  CERTWARDEN_RENEW_THRESHOLD_DAYS=009
  export CERTWARDEN_RENEW_THRESHOLD_DAYS
  _cw_now_epoch() { printf '%s\n' 1924214399; }
  run cw_deploy_reconcile
  [ "$status" -eq 0 ]
  [ "$output" = "renew" ]
}

@test "apply: write guard failure makes no Admin request" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  cw_deploy_before_write() { return 2; }

  run cw_deploy_apply "$key_file" "$fullchain_file"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_admin_requests)" ]
}

@test "publish: write guard failure leaves issued copy but makes no Admin request" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  cw_deploy_before_write() { return 2; }

  run cw_deploy_publish "$key_file" "$fullchain_file"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -n "$(cw_test_issued_json 1)" ]
  [ -z "$(cw_test_admin_put_requests)" ]
}

@test "publish: matching fencing token writes issued copy and SSL resource" {
  key=$'-----BEGIN PRIVATE KEY-----\nkey\n-----END PRIVATE KEY-----\n'
  fullchain=$'-----BEGIN CERTIFICATE-----\ncert\n-----END CERTIFICATE-----\n'
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s' "$key" > "$key_file"
  printf '%s' "$fullchain" > "$fullchain_file"
  etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" --dial-timeout=1s --command-timeout=4s \
    put /locks/certwarden test-marker > /dev/null
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_publish \
    "$key_file" "$fullchain_file" /locks/certwarden test-marker
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  issued=$(cw_test_issued_json 1)
  printf '%s' "$issued" | jq -e --arg key "$key" --arg cert "$fullchain" \
    '.key == $key and .fullchain == $cert' > /dev/null
  put=$(cw_test_admin_put_requests)
  printf '%s' "$put" | jq -e --arg key "$key" --arg cert "$fullchain" \
    '.body | fromjson | .key == $key and .cert == $cert' > /dev/null
}

@test "publish: stale fencing token writes neither issued copy nor Admin request" {
  key_file=$BATS_TEST_TMPDIR/key.pem
  fullchain_file=$BATS_TEST_TMPDIR/fullchain.pem
  printf '%s\n' '-----BEGIN PRIVATE KEY-----' 'key' '-----END PRIVATE KEY-----' > "$key_file"
  printf '%s\n' '-----BEGIN CERTIFICATE-----' 'cert' '-----END CERTIFICATE-----' > "$fullchain_file"
  etcdctl --endpoints="$CERTWARDEN_ETCD_ENDPOINTS" --dial-timeout=1s --command-timeout=4s \
    put /locks/certwarden other-marker > /dev/null
  cw_test_admin_respond_put 200 '{"value":{}}'

  run cw_deploy_publish \
    "$key_file" "$fullchain_file" /locks/certwarden test-marker
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -z "$(cw_test_issued_json 1)" ]
  [ -z "$(cw_test_admin_requests)" ]
}