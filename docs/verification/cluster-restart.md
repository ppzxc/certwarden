# Cluster restart matrix

## 하위 기능

- Distinguish process restart, volume-preserving container recreation, volume-deleting reinitialization, simultaneous full-stack restart, and dependency-ordered restart.
- Preserve issued copy, SSL resource, serving fingerprint, and volumes for process/recreate scenarios.
- Prove keep Cycles after volume-preserving restarts perform no ACME call and no SSL write.
- Force a DNS-01 renewal after process and volume-preserving recreate restarts and prove all APISIX endpoints replace the fingerprint.
- Reinitialize from empty volumes as a fresh first issuance with a new fingerprint and later `recorded_at`.
- Restore etcd quorum, all APISIX endpoints, and a clear lock after every scenario.

## 사용자 진입점

The operator restarts the whole simulated cluster using the five lifecycle modes. The observable end state is:

- `scenarios/restart-matrix/result.json` has `result: "success"`.
- `cluster-restart-process`: container IDs and volumes are unchanged; state and fingerprint survive, then a forced renewal changes the fingerprint.
- `cluster-recreate-preserve`: container IDs change, volumes and state survive, then a forced renewal changes the fingerprint.
- `cluster-restart-simultaneous` and `cluster-restart-ordered`: all services and Certwarden contexts converge with one fingerprint and clear lock. These full-stack modes also restart the in-memory Pebble CA, so they prove keep/no-ACME behavior rather than post-restart ACME renewal.
- `cluster-reinit-volumes`: old volumes/state are gone, fresh issuance occurs, and the new `recorded_at` is later.

## 하네스 구동법

Run from the repository root in one shell. The aggregate command runs all five modes in order and places reinitialization last:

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
sh tests/e2e/cluster/run.sh drive restart-matrix
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

For the one-shot wrapper, use `make test-e2e-cluster-restart` with the same exports. Verify the aggregate and reinitialization results:

```sh
run=$(cat .e2e-evidence/cluster-current)
jq -e '.result == "success"' "$run/scenarios/restart-matrix/result.json"
for name in cluster-restart-process cluster-recreate-preserve; do
  jq -e '.result == "success" and .renewal_rc == 0 and (.renewed_fingerprint | length) > 0' "$run/scenarios/$name/result.json"
done
for name in cluster-restart-simultaneous cluster-restart-ordered; do
  jq -e '.result == "success" and .keep_cycle_rc == 0 and .state_preserved == true' "$run/scenarios/$name/result.json"
done
jq -e '.result == "success" and .fresh_issuance == true' "$run/scenarios/cluster-reinit-volumes/result.json"
cat "$run/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- Volume deletion is reinitialization, not recovery. Never report it as preserved state.
- Keep reinitialization last in a shared run because it deletes the baseline used by the other scenarios.
- Simultaneous restart can start APISIX before etcd is ready; record readiness and prove final convergence rather than assuming startup order.
- This is a single-host Compose simulation, not real host power/network failure proof.
