# Cluster deploy-only recovery

## 하위 기능

- Use an external Admin proxy to block the APISIX SSL PUT after the issued copy is written.
- Terminate the writing Cycle and stop the CA/DNS dependencies.
- Let a different Node recover from the shared issued copy without ACME.
- Converge all three APISIX endpoints on the recovered Certificate and release the lock.

## 사용자 진입점

The operator interrupts a Cycle after the issued-copy write and before the APISIX write, then starts a different Node while ACME is unavailable. The observable end state is:

- `scenarios/cross-node-deploy-recovery/result.json` has `result: "success"` and `rc: 0`.
- The recovery Cycle exits 0 while Pebble and challtestsrv are stopped.
- The issued copy metadata is unchanged and all three APISIXes serve the recovered fingerprint.
- No private-key block appears in evidence and the lock is clear.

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
sh tests/e2e/cluster/run.sh scenario cross-node-deploy-recovery
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

Verify the scenario result and clean lock:

```sh
run=$(cat .e2e-evidence/cluster-current)
jq -e '.result == "success" and .rc == 0' "$run/scenarios/cross-node-deploy-recovery/result.json"
jq -e '.state == "clear"' "$run/locks/certwarden.json"
cat "$run/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- This is a nightly/manual scenario, not part of the PR `drive all` path.
- The Admin proxy is an external test-only fault injector. Do not add product test hooks.
- The recovery Node must not call ACME. Check the recovery Cycle log and the unchanged issued-copy metadata.
- Run this scenario after the cluster has a baseline; the scenario creates one if needed, but a previous failed run must be cleaned with its own `down` first.
