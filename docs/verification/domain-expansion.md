# Single-Node domain expansion

## 하위 기능

- Start from empty state with a one-name Domain set (`alpha.certwarden.test`).
- Expand the Domain set to `alpha.certwarden.test,beta.certwarden.test` and force a DNS-01 renewal.
- Replace the one-domain Certificate with a two-domain Certificate and update the same SSL resource.
- Verify one SSL resource, the expanded SNI list, the issued copy, and a clear lock.
- Leave the expanded Certificate serving after the feature completes.

## 사용자 진입점

The operator changes the Domain set and runs a write-required Cycle. The observable end state is:

- `scenarios/domain-expansion/result.json` has `result: "success"`, `tier: "pr"`, `topology: "single-node-bridge"`, `simulation: true`, `before_domains: ["alpha.certwarden.test"]`, and both names in `after_domains`.
- The serving Certificate covers both names and its fingerprint differs from the one-domain Certificate.
- The single SSL resource has `snis: ["alpha.certwarden.test", "beta.certwarden.test"]`.
- The issued copy's `fullchain_sha256` equals the expanded serving Certificate fingerprint.
- `features/domain-expansion.json` has `result: "success"` and `rc: 0`.
- `security/private-key-scan.txt` says `private key scan: clean`.

## 하네스 구동법

Run from the repository root in one shell. `drive domain-expansion` resets the disposable Domain state first, so run it against a staged run that can be reused:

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
sh tests/e2e/run.sh drive domain-expansion
sh tests/e2e/run.sh collect
sh tests/e2e/run.sh down
```

`make test-e2e` also runs this feature second, immediately after first
issuance and before renewal. Verify the retained evidence:

```sh
run=$(cat .e2e-evidence/current)
jq -e '.result == "success" and .rc == 0 and .tier == "pr" and .topology == "single-node-bridge" and .simulation == true and .before_sha256 != .after_sha256 and .issued_fullchain_sha256 == .after_sha256' "$run/scenarios/domain-expansion/result.json"
jq -e '.result == "success" and .rc == 0' "$run/features/domain-expansion.json"
jq -e '.snis == ["alpha.certwarden.test", "beta.certwarden.test"]' "$run/apisix/ssl-1.json"
cat "$run/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- Domain expansion is a forced DNS-01 renewal, not a deploy-only SNI edit. The new Certificate must contain both names.
- The feature resets the disposable SSL/issued state before it starts. Do not run it before other features that expect a baseline.
- The one-domain initial Certificate must not already cover `beta.certwarden.test`; otherwise the test cannot prove expansion.
- This proves the single-Node path. The cluster feature is separate and verifies all three APISIX endpoints.
