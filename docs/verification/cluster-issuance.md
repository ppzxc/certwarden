# Cluster first issuance and propagation

## 하위 기능

- Start one real `run-cycle` on Node A in an empty three-Node single-host simulation.
- Issue one Certificate for the whole Domain set through Pebble and DNS-01 with challtestsrv.
- Write one issued copy and one SSL resource into the shared etcd namespace.
- Serve the same Domain set and Certificate fingerprint from all three APISIX endpoints.
- Release the shared lock and retain redacted per-Node and per-APISIX evidence.

## 사용자 진입점

The operator starts one Node's Cycle while the other two Node contexts are idle. The observable end state is:

- `features/issuance.json` has `result: "success"` and `rc: 0`.
- Exactly one issued copy and one SSL resource exist for the Domain set.
- All three APISIX serving endpoints present the same fingerprint.
- `locks/certwarden.json` has `state: "clear"`.
- `security/private-key-scan.txt` says `private key scan: clean`.

## 하네스 구동법

Run from the repository root in one shell. This block uses the isolated cluster port block; do not run another cluster with the same exports at the same time.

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
sh tests/e2e/cluster/run.sh drive issuance
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

After `down`, check the retained evidence:

```sh
run=$(cat .e2e-evidence/cluster-current)
jq -e '.result == "success" and .rc == 0' "$run/features/issuance.json"
jq -e '.state == "clear"' "$run/locks/certwarden.json"
jq -e '.result == "success" and .exit_code == 0' "$run/manifest.json"
cat "$run/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`. The manifest and per-APISIX serving observations must remain after cleanup.

## 함정

- This is a single-host Docker Compose simulation. It does not prove a real three-host deployment, host networking, or host-failure behavior.
- `drive issuance` requires an empty cluster. Do not use a run that already has an issued copy or SSL resource.
- A Cycle exit code alone is not enough. Verify the shared issued copy, one SSL resource, all three serving fingerprints, and lock state.
- Cloudflare, public DNS, and Let's Encrypt staging are separate manual gates and are not exercised here.
