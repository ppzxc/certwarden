# Process restart

## 하위 기능

- Restart the existing etcd and APISIX containers with `docker compose restart`.
- Keep the same container IDs and named volumes.
- Preserve the serving Certificate fingerprint, issued-copy `recorded_at`, and
  APISIX SSL `update_time`.
- Run a keep Cycle after the restart and prove it does not reissue or write the
  SSL resource.
- Then force a DNS-01 renewal and prove the same containers/volumes serve the
  replacement Certificate.

## 사용자 진입점

The user restarts the service processes without recreating containers or
deleting volumes, then starts a keep Cycle. The observable end state is:

- `persistence/restart-process-result.json` has `result: "success"`,
  `restart_rc: 0`, `container_ids_unchanged: true`,
  `volumes_preserved: true`, `state_preserved: true`, and `keep_cycle_rc: 0`.
- `persistence/process-before.json` and `process-after.json` retain the same
  serving fingerprint, issued `recorded_at`, SSL `update_time`, container IDs,
  and volumes.
- `persistence/keep-after-process-restart-result.json` proves the post-restart
  Cycle made no ACME call and no Admin write.
- `persistence/restart-process-result.json` records `renewal_rc: 0` and a
  non-empty `renewed_fingerprint`; the renewed serving fingerprint differs
  from the pre-restart fingerprint.
- `features/restart-process.json` reports `result: "success"` and `rc: 0`.

## 하네스 구동법

Run this complete block from the repository root in one shell. First issuance
is the required state before the process restart.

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
sh tests/e2e/run.sh drive restart-process
sh tests/e2e/run.sh collect
sh tests/e2e/run.sh down
```

After `down`, verify process-restart semantics, preserved state, and the clean
private-key scan:

```sh
cat .e2e-evidence/current
jq -e '.result == "success" and .rc == 0' "$(cat .e2e-evidence/current)/features/restart-process.json"
jq -e '.result == "success" and .restart_rc == 0 and .container_ids_unchanged == true and .volumes_preserved == true and .state_preserved == true and .keep_cycle_rc == 0 and .renewal_rc == 0 and (.renewed_fingerprint | length) > 0' "$(cat .e2e-evidence/current)/persistence/restart-process-result.json"
jq -e '.result == "success" and .acme_invoked == false and .fingerprint_unchanged == true and .issued_recorded_at_unchanged == true and .ssl_update_time_unchanged == true' "$(cat .e2e-evidence/current)/persistence/keep-after-process-restart-result.json"
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- `docker compose restart` proves process restart, not container recreation.
  Container IDs must remain unchanged.
- A surviving container alone is insufficient. The APISIX serving
  Certificate, issued copy, SSL resource, volumes, and post-restart keep Cycle
  must all be checked.
- This is a single-Node process restart. It does not prove cluster quorum,
  rolling restart, host failure, or real three-host behavior.
- Use `down` after collecting evidence; `down` removes this run's resources but
  intentionally leaves the evidence directory.
