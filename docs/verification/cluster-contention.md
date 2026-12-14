# Cluster contention and role handoff

## 하위 기능

- Align three real `run-cycle` starts on an empty cluster without relying on exact scheduling.
- Elect exactly one ACME leader; non-leaders exit 0 with `점유` or a later keep result.
- Assign the non-leader Nodes to a no-op keep and a DNS-01 renewal.
- Prove one issued copy, one SSL resource, no duplicate writes, and a clear lock.

## 사용자 진입점

The operator starts all three Node contexts together. The observable end state is:

- `scenarios/contention/result.json` names one leader and records all three Node results.
- Exactly one Cycle performs ACME issuance; the other two exit 0.
- `scenarios/keep/result.json` shows no ACME call, no SSL write, and no fingerprint change.
- `scenarios/renewal/result.json` shows DNS-01 renewal and a new shared fingerprint.
- The lock is clear and no private-key block appears in evidence.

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
sh tests/e2e/cluster/run.sh drive contention
sh tests/e2e/cluster/run.sh drive keep
sh tests/e2e/cluster/run.sh drive renewal
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

Verify the role results, DNS-01 renewal, and clean lock:

```sh
run=$(cat .e2e-evidence/cluster-current)
jq -e '.leader | length > 0' "$run/scenarios/contention/result.json"
jq -e '.acme == false and .ssl_write == false' "$run/scenarios/keep/result.json"
jq -e '.dns01 == true and .acme == true' "$run/scenarios/renewal/result.json"
jq -e '.state == "clear"' "$run/locks/certwarden.json"
cat "$run/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- `drive keep` and `drive renewal` depend on the role assignment written by `drive contention`; run contention first in the same run.
- Do not treat concurrent start as proof of a simultaneous lock race. The assertion is one leader, non-leader exit 0, and one final state.
- Keep uses a read-only Admin key, blank ACME settings, and a zero Renewal threshold so an accidental write fails closed.
- This is a single-host simulation, not real three-host or host-failure proof.
