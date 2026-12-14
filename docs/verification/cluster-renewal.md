# Cluster renewal

## 하위 기능

- Run a write-required Cycle on a Node different from the contention leader and keep Node.
- Renew through DNS-01 with challtestsrv and the shared etcd lock.
- Replace the Certificate in the same single SSL resource.
- Converge all three APISIX serving endpoints on the new fingerprint with no old fingerprint remaining.

## 사용자 진입점

The operator starts a renewal-condition Cycle after cluster issuance and role assignment. The observable end state is:

- `scenarios/renewal/result.json` has `dns01: true`, `acme: true`, and a new `after_sha256`.
- `before_sha256` and `after_sha256` differ and no APISIX serves the old fingerprint.
- `features/renewal.json` has `result: "success"` and `rc: 0`.
- The issued copy and all three APISIX serving endpoints share the new fingerprint; the lock is clear.

## 하네스 구동법

Run from the repository root in one shell:

```sh
git submodule update --init --recursive

export CW_E2E_PEBBLE_PORT=35000
export CW_E2E_PEBBLE_MGMT_PORT=36000
export CW_E2E_CHALLTESTSRV_DNS_PORT=39053
export CW_E2E_CHALLTESTSRV_HTTP_PORT=39055
export CW_E2E_ETCD1_PORT=33379
export CW_E2E_ETCD2_PORT=33380
export CW_E2E_ETCD3_PORT=33381
export CW_E2E_APISIX1_ADMIN_PORT=40180
export CW_E2E_APISIX2_ADMIN_PORT=40181
export CW_E2E_APISIX3_ADMIN_PORT=40182
export CW_E2E_APISIX1_SSL_PORT=40343
export CW_E2E_APISIX2_SSL_PORT=40344
export CW_E2E_APISIX3_SSL_PORT=40345

sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
sh tests/e2e/cluster/run.sh drive all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

`drive all` establishes the contention/keep/contexts baseline and then runs renewal on the third Node. Verify the retained result:

```sh
run=$(cat .e2e-evidence/cluster-current)
jq -e '.result == "success" and .rc == 0' "$run/features/renewal.json"
jq -e '.dns01 == true and .acme == true and .before_sha256 != .after_sha256' "$run/scenarios/renewal/result.json"
jq -e '.state == "clear"' "$run/locks/certwarden.json"
cat "$run/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- Renewal needs a valid baseline Certificate. Use the complete `drive all` sequence rather than pointing at a previous run.
- A changed fingerprint is required; a successful Cycle alone does not prove renewal.
- The renewed issued fullchain and all three serving fingerprints must match. An old fingerprint on any APISIX is a failure.
- This proves Pebble/challtestsrv DNS-01 only, not Cloudflare, public DNS, or Let's Encrypt staging.
