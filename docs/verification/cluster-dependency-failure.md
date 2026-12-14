# Cluster dependency failure

## 하위 기능

- Stop one APISIX and keep serving from the other two while a surviving Node writes successfully.
- Converge the restarted APISIX, then restart all APISIXes with etcd intact.
- Pause Pebble and stop challtestsrv during forced renewal to prove CA/DNS failure isolation.
- Preserve issued copy, SSL resource, lock, and serving Certificate during dependency failure.
- Recover with the next Cycle and converge all three APISIXes.

## 사용자 진입점

The operator removes one serving endpoint, then the CA and DNS dependencies, while observing the remaining service. The observable end state is:

- `scenarios/apisix-failure/result.json` and `scenarios/ca-dns-failure/result.json` have `result: "success"`.
- A surviving Node completes a write-required Cycle while one APISIX is down.
- Failed CA/DNS Cycles exit non-zero with no partial issued/SSL/lock writes and unchanged serving Certificates.
- Restored dependencies converge on a new fingerprint, and the lock is clear.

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
sh tests/e2e/cluster/run.sh drive failure-recovery
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

Verify both scenario results and clean private-key scan:

```sh
run=$(cat .e2e-evidence/cluster-current)
jq -e '.result == "success"' "$run/scenarios/apisix-failure/result.json"
jq -e '.result == "success"' "$run/scenarios/ca-dns-failure/result.json"
jq -e '.state == "clear"' "$run/locks/certwarden.json"
cat "$run/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- Failed dependency Cycles are expected to exit non-zero. Their issued copy, SSL resource, lock, and serving fingerprint must remain unchanged.
- Pebble is paused, not stopped, so its in-memory account state survives. challtestsrv is stateless and is stopped.
- Failure and recovery use different Nodes so stale ACME account state cannot mask the injected failure.
- These are nightly/manual scenarios, not PR `drive all`. They do not prove Cloudflare, public DNS, or Let's Encrypt staging.
