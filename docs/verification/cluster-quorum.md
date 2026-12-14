# Cluster quorum and rolling restart

## 하위 기능

- Keep quorum 2 and successful writes with one etcd member stopped.
- Lose quorum with two members stopped and fail the Cycle before ACME or writes.
- Preserve the existing serving Certificate and issued/SSL/lock state during quorum loss.
- Restore members and converge with a later Cycle.
- Roll all three etcd members one at a time with health, quorum, and a successful Cycle after each restart.

## 사용자 진입점

The operator removes one etcd member, then two, then restores and rolls the cluster. The observable end state is:

- `features/etcd-one-member-down.json` has `result: "success"` with two healthy members.
- `features/etcd-quorum-loss.json` has `result: "success"`; the failed Cycle has a non-zero rc and performs no ACME or write.
- `features/etcd-rolling-restart.json` has `result: "success"`; all three Cycles after member restarts succeed.
- Final quorum is three healthy members with one leader, one shared APISIX fingerprint, and a clear lock.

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
sh tests/e2e/cluster/run.sh drive etcd-one-member-down
sh tests/e2e/cluster/run.sh drive etcd-quorum-loss
sh tests/e2e/cluster/run.sh drive etcd-rolling-restart
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

Verify the three scenario results, quorum states, and lock:

```sh
run=$(cat .e2e-evidence/cluster-current)
jq -e '.result == "success"' "$run/features/etcd-one-member-down.json"
jq -e '.healthy_members == 2 and .quorum_possible == true' "$run/scenarios/one-member-degraded/quorum.json"
jq -e '.result == "success"' "$run/features/etcd-quorum-loss.json"
jq -e '.quorum_possible == false' "$run/scenarios/quorum-loss-degraded/quorum.json"
jq -e '.result == "success"' "$run/features/etcd-rolling-restart.json"
jq -e '.state == "clear"' "$run/locks/certwarden.json"
cat "$run/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- Quorum-loss Cycles must fail before ACME, issued-copy, or Admin writes. Check Admin write-count evidence, not only the non-zero exit code.
- Existing APISIX serving Certificates must remain during quorum loss; a changed fingerprint is a failure.
- `etcd-quorum-loss` restores members before the rolling scenario. Keep the order shown above.
- This is a single-host simulation. It does not prove real host, rack, or network failure.
