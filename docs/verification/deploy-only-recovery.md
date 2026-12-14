# Deploy-only recovery

## 하위 기능

- Make a real Cycle obtain a Certificate while the read-only APISIX Admin key
  deliberately rejects the SSL resource write.
- Preserve the issued copy at `/certwarden/issued/2` and release the lock after
  that failed deploy.
- Stop Pebble and challtestsrv, removing the CA and DNS path.
- Run the next Cycle with the working Admin key and observe deploy-only recovery
  from the issued copy to APISIX for `recovery.certwarden.test`.

## 사용자 진입점

The user has an issued copy that did not reach APISIX, then starts another Cycle
while ACME and DNS are unavailable. The observable end state is:

- `cycles/recovery-issue.rc` is intentionally nonzero for the injected Admin
  write failure, while `cycles/recovery-deploy.rc` is `0`.
- `issued/2.json` exists and APISIX serves a Certificate covering
  `recovery.certwarden.test`.
- `certificates/recovery.json` records the recovered serving fingerprint.
- `features/recovery.json` and the lock state show success and `clear`.
- The successful recovery is deploy-only; it does not depend on a live CA/DNS.

## 하네스 구동법

Run this complete block from the repository root in one shell. The recovery
feature creates its own issuance/deploy-failure setup, so first issuance is not
a prerequisite. Run recovery last in a shared run because the harness stops
Pebble and challtestsrv.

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
sh tests/e2e/run.sh drive recovery
sh tests/e2e/run.sh collect
sh tests/e2e/run.sh down
```

After `down`, verify the intentional setup failure, successful recovery, and
clean private-key scan:

```sh
cat .e2e-evidence/current
jq -e '.result == "success" and .rc == 0' "$(cat .e2e-evidence/current)/features/recovery.json"
[ "$(cat "$(cat .e2e-evidence/current)/cycles/recovery-issue.rc")" -ne 0 ]
[ "$(cat "$(cat .e2e-evidence/current)/cycles/recovery-deploy.rc")" -eq 0 ]
jq -e '.recorded_at > 0 and .key_bytes > 0 and .fullchain_bytes > 0 and .lease == 0' "$(cat .e2e-evidence/current)/issued/2.json"
jq -e '.state == "clear"' "$(cat .e2e-evidence/current)/locks/certwarden.json"
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- The nonzero `recovery-issue` exit is the expected injected deploy failure, not
  a failed recovery. The following `recovery-deploy` Cycle must exit zero and
  converge APISIX while Pebble and challtestsrv are stopped.
- The recovery feature uses SSL resource `2` and issued copy `2`; do not assert
  only `ssls/1` or `issued/1` for this journey.
- `collect` observes the final state through APISIX and etcd after CA/DNS are
  stopped. That still proves deploy-only recovery; it does not prove ACME
  availability.
- Run `down` after this feature. Restart the environment for any later feature
  that needs Pebble or challtestsrv.
