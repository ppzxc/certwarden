# Volume-deleting reinitialization

## 하위 기능

- Delete the run's containers, network, and named volumes with `docker compose
  down -v --remove-orphans`.
- Verify the old containers, volumes, SSL resource, and issued copy are gone.
- Start the same run definition again and prove the next Cycle is a fresh first
  issuance.
- Require a new serving Certificate fingerprint and a later issued-copy
  `recorded_at`; never report this destructive path as recovery.

## 사용자 진입점

The user intentionally deletes all persistent Certwarden/APISIX state and starts
again. The observable end state is:

- `persistence/reinit-volumes-result.json` has `result: "success"`,
  `down_rc: 0`, `up_rc: 0`, `resources_removed: true`,
  `ssl_absent_before_cycle: true`, `issued_absent_before_cycle: true`,
  `cycle_rc: 0`, `new_certificate: true`, `issued_copy_valid: true`,
  `lock_clear: true`, and `fresh_issuance: true`.
- `persistence/reinit-before.json` and `reinit-after.json` have different
  serving fingerprints and the later `issued_recorded_at` is greater.
- `cycles/reinit-cycle.rc` is `0`, `certificates/reinit-first.json` exists,
  and a valid `/certwarden/issued/1` has been recreated.
- `features/reinit-volumes.json` reports `result: "success"` and `rc: 0`.

## 하네스 구동법

Run this complete block from the repository root in one shell. First issuance
creates the old state that reinitialization must destroy. This procedure
intentionally deletes only the current run's volumes, never a user's external
environment.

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
sh tests/e2e/run.sh drive reinit-volumes
sh tests/e2e/run.sh collect
sh tests/e2e/run.sh down
```

After `down`, verify removal, fresh issuance, advanced issuance time, and the
clean private-key scan:

```sh
cat .e2e-evidence/current
jq -e '.result == "success" and .rc == 0' "$(cat .e2e-evidence/current)/features/reinit-volumes.json"
jq -e '.result == "success" and .down_rc == 0 and .up_rc == 0 and .resources_removed == true and .ssl_absent_before_cycle == true and .issued_absent_before_cycle == true and .cycle_rc == 0 and .new_certificate == true and .issued_copy_valid == true and .lock_clear == true and .fresh_issuance == true' "$(cat .e2e-evidence/current)/persistence/reinit-volumes-result.json"
before_fp=$(jq -r '.serving_sha256' "$(cat .e2e-evidence/current)/persistence/reinit-before.json")
after_fp=$(jq -r '.serving_sha256' "$(cat .e2e-evidence/current)/persistence/reinit-after.json")
before_time=$(jq -r '.issued_recorded_at' "$(cat .e2e-evidence/current)/persistence/reinit-before.json")
after_time=$(jq -r '.issued_recorded_at' "$(cat .e2e-evidence/current)/persistence/reinit-after.json")
[ -n "$before_fp" ] && [ -n "$after_fp" ] && [ "$before_fp" != "$after_fp" ] && [ "$after_time" -gt "$before_time" ]
printf 'reinitialized fingerprint: %s\n' "$after_fp"
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
```

The fingerprint/time check must exit 0 and the final line must be
`private key scan: clean`.

## 함정

- Volume deletion is destructive reinitialization, not recovery. The old SSL
  resource and issued copy must be absent before the new Cycle.
- A successful deploy alone does not distinguish reinitialization from recovery.
  Require a new fingerprint and strictly greater `recorded_at`.
- `down -v` is scoped to the harness-owned run. Never substitute the root
  production Compose project or a user-managed environment.
- The final `down` preserves evidence even though it removes the new run's
  disposable volumes. Do not confuse this with `make clean`, which only removes
  `.cache` and does not stop a run.
