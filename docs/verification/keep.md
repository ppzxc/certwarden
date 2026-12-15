# Keep

## 하위 기능

- Run a real Cycle against a valid, unexpired serving Certificate.
- Force the Renewal threshold to zero and blank the ACME settings so an
  accidental issuance attempt fails instead of reaching a CA.
- Use the read-only APISIX Admin key so an accidental SSL write fails.
- Assert no ACME invocation, no SSL write, unchanged serving fingerprint,
  unchanged issued-copy `recorded_at`, unchanged APISIX SSL `update_time`, and
  a released lock.

## 사용자 진입점

The user starts a Cycle while the serving Certificate is outside the Renewal
threshold. The observable end state is a successful no-op:

- `cycles/keep.rc` is `0`.
- `persistence/keep-result.json` has `result: "success"`,
  `acme_invoked: false`, `lock_clear: true`, `issued_copy_valid: true`,
  `serving_certificate: true`, and all three unchanged checks `true`.
- `features/keep.json` reports `result: "success"` and `rc: 0`.

## 하네스 구동법

Run this complete block from the repository root in one shell. First issuance
is the required setup for the keep Cycle.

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
sh tests/e2e/run.sh drive keep
sh tests/e2e/run.sh collect
sh tests/e2e/run.sh down
```

After `down`, verify every no-op assertion and the retained evidence:

```sh
cat .e2e-evidence/current
jq -e '.result == "success" and .rc == 0' "$(cat .e2e-evidence/current)/features/keep.json"
jq -e '.result == "success" and .cycle_rc == 0 and .acme_invoked == false and .lock_clear == true and .issued_copy_valid == true and .serving_certificate == true and .fingerprint_unchanged == true and .issued_recorded_at_unchanged == true and .ssl_update_time_unchanged == true' "$(cat .e2e-evidence/current)/persistence/keep-result.json"
jq -e '.state == "clear"' "$(cat .e2e-evidence/current)/locks/certwarden.json"
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- Keep must follow a real issuance in this run; an empty APISIX endpoint has
  nothing to preserve and is not a keep proof. If the serving certificate or
  issued copy cannot be read, the harness fails read-only and never starts a
  write-capable issuance Cycle from `drive keep`.
- A zero exit code alone is insufficient. All three unchanged checks must be
  true, and `acme_invoked` must be false.
- The blank ACME settings and read-only Admin key are intentional tripwires.
  Do not replace them with working write credentials.
- The harness compares APISIX `update_time` as well as the Certificate
  fingerprint; an SSL rewrite with the same Certificate is still a failure.
