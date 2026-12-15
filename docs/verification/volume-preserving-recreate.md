# Volume-preserving recreate

## 하위 기능

- Force-recreate the etcd and APISIX containers with `docker compose up -d
  --force-recreate` while retaining named volumes.
- Require new etcd and APISIX container IDs.
- Preserve the volume names, serving Certificate fingerprint, issued-copy
  `recorded_at`, and APISIX SSL `update_time`.
- Run a keep Cycle after recreation and prove it performs no ACME or Admin
  write.
- Then force a DNS-01 renewal and prove the same volumes and new containers
  serve the replacement Certificate.

## 사용자 진입점

The user recreates the containers but keeps their persistent volumes, then
starts a keep Cycle. The observable end state is:

- `persistence/recreate-preserve-result.json` has `result: "success"`,
  `recreate_rc: 0`, `container_ids_changed: true`,
  `volumes_preserved: true`, `state_preserved: true`, and `keep_cycle_rc: 0`.
- `persistence/recreate-before.json` and `recreate-after.json` show different
  container IDs and the same volumes and issuance state.
- `persistence/keep-after-recreate-preserve-result.json` proves no ACME call,
  unchanged fingerprint, issued copy, and SSL update time.
- `persistence/recreate-preserve-result.json` records `renewal_rc: 0` and a
  non-empty `renewed_fingerprint`; the renewed serving fingerprint differs
  from the pre-recreate fingerprint.
- `features/recreate-preserve.json` reports `result: "success"` and `rc: 0`.

## 하네스 구동법

Run this complete block from the repository root in one shell. First issuance
is the required state before recreation.

```sh
git submodule update --init --recursive

export CW_E2E_PEBBLE_PORT=46400
export CW_E2E_PEBBLE_MGMT_PORT=46401
export CW_E2E_CHALLTESTSRV_DNS_PORT=48453
export CW_E2E_CHALLTESTSRV_HTTP_PORT=48455
export CW_E2E_ETCD_PORT=42779
export CW_E2E_APISIX_ADMIN_PORT=49580
export CW_E2E_APISIX_SSL_PORT=49843

sh tests/e2e/run.sh up
sh tests/e2e/run.sh doctor
sh tests/e2e/run.sh drive issuance
sh tests/e2e/run.sh drive recreate-preserve
sh tests/e2e/run.sh collect
sh tests/e2e/run.sh down
```

After `down`, verify the new containers, preserved volumes/state, and clean
private-key scan:

```sh
cat .e2e-evidence/current
jq -e '.result == "success" and .rc == 0' "$(cat .e2e-evidence/current)/features/recreate-preserve.json"
jq -e '.result == "success" and .recreate_rc == 0 and .container_ids_changed == true and .volumes_preserved == true and .state_preserved == true and .keep_cycle_rc == 0 and .renewal_rc == 0 and (.renewed_fingerprint | length) > 0' "$(cat .e2e-evidence/current)/persistence/recreate-preserve-result.json"
jq -e '.result == "success" and .acme_invoked == false and .fingerprint_unchanged == true and .issued_recorded_at_unchanged == true and .ssl_update_time_unchanged == true' "$(cat .e2e-evidence/current)/persistence/keep-after-recreate-preserve-result.json"
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- This is not a process restart: both service container IDs must change. It is
  also not reinitialization: the named volumes and issuance state must remain.
- Reusing the same volume names alone does not prove preservation. Compare the
  serving fingerprint, issued `recorded_at`, SSL `update_time`, and keep Cycle.
- This does not prove an upgrade, image rebuild, host migration, or cluster
  recreate. The harness recreates only the disposable single-Node services.
- `down` at the end deletes this run's disposable volumes; the preserved
  evidence remains under `.e2e-evidence/`.
