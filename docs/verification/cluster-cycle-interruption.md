# Cluster Cycle interruption and recovery

## 하위 기능

- Send SIGTERM to an active Cycle and prove exit 143 with lock release.
- Send SIGKILL after lock acquisition and prove the lease/marker survives while another Node reports `점유`.
- Revoke the surviving lease during cleanup instead of waiting for its 1200-second expiry.
- Recover a post-issued-copy/pre-APISIX Cycle from a different Node without ACME.
- Converge after an APISIX write that completed before the Cycle was killed.

## 사용자 진입점

The operator kills a Cycle at external fault-injection points and starts another Node. The observable end state is:

- `scenarios/sigterm-active-cycle/result.json`, `sigkill-lock-lease`, `cross-node-deploy-recovery`, `pre-issued-failure`, and `post-apisix-pre-lock-release` all have `result: "success"`.
- SIGTERM exits 143 and releases the lock; SIGKILL leaves a lease that is inspected and revoked.
- Cross-Node deploy-only recovery performs no ACME call and all APISIXes converge.
- Private-key scans are clean and the lock is clear.

## 하네스 구동법

Run from the repository root in one shell. `scenario all` executes the five interruption scenarios in order:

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
sh tests/e2e/cluster/run.sh scenario all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

Verify the scenario results and lock:

```sh
run=$(cat .e2e-evidence/cluster-current)
for name in sigterm-active-cycle sigkill-lock-lease cross-node-deploy-recovery pre-issued-failure post-apisix-pre-lock-release; do
  jq -e '.result == "success" and .rc == 0' "$run/scenarios/$name/result.json"
done
jq -e '.state == "clear"' "$run/locks/certwarden.json"
cat "$run/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- Do not wait for the 1200-second lease. Inspect it, then revoke it during scenario cleanup.
- The post-APISIX/pre-lock-release kill window is timing-sensitive and belongs to the manual tier; do not treat a missed window as success.
- Admin proxy and signals are external fault injection. Product code has no test-only interruption hooks.
- `scenario all` includes the manual timing-sensitive scenario and is not PR
  `drive all`. Scheduled nightly CI uses `scenario nightly`, which leaves the
  manual scenario unexecuted/`unverified`; run `scenario manual` or `scenario
  all` only for an explicitly manual acceptance run.
