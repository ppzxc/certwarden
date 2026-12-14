# Renewal

## 하위 기능

- Run a second real `run-cycle` after first issuance.
- Use Pebble's short Certificate lifetime and the configured Renewal threshold
  to make the next Cycle renew without waiting for a production lifetime.
- Replace the Certificate in the same single SSL resource and serve it through
  APISIX.
- Keep one Domain set on the replacement Certificate and release the Cycle lock.

## 사용자 진입점

The user first performs first issuance, then starts another Cycle while the
short-lived serving Certificate is within the Renewal threshold. The observable
end state is:

- `cycles/cycle-2.rc` is `0`.
- `certificates/before-renewal.sha256` and `certificates/second.sha256` differ.
- The replacement served Certificate still covers both names, uses P-384, and
  has the expected short lifetime.
- `features/renewal.json` reports `result: "success"` and `rc: 0`; the lock is
  clear.

## 하네스 구동법

Run this complete block from the repository root in one shell. The explicit
`drive issuance` is the prerequisite for renewal; do not point this procedure
at a previous run's state.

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
sh tests/e2e/run.sh drive renewal
sh tests/e2e/run.sh collect
sh tests/e2e/run.sh down
```

After `down`, verify the retained result, changed fingerprint, and clean
private-key scan:

```sh
cat .e2e-evidence/current
jq -e '.result == "success" and .rc == 0' "$(cat .e2e-evidence/current)/features/issuance.json"
jq -e '.result == "success" and .rc == 0' "$(cat .e2e-evidence/current)/features/renewal.json"
jq -e '.state == "clear"' "$(cat .e2e-evidence/current)/locks/certwarden.json"
first=$(cat "$(cat .e2e-evidence/current)/certificates/before-renewal.sha256")
second=$(cat "$(cat .e2e-evidence/current)/certificates/second.sha256")
[ -n "$first" ] && [ -n "$second" ] && [ "$first" != "$second" ]
printf 'renewed fingerprint: %s\n' "$second"
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
```

The fingerprint check must exit 0 and the final line must be
`private key scan: clean`.

## 함정

- Renewal is not a valid first operation on an empty environment. Run first
  issuance in the same run and observe it before driving renewal.
- A successful Cycle exit alone does not prove renewal. Compare the before and
  after APISIX serving fingerprints; the served fingerprint must change.
- This proves Pebble-driven renewal only. It does not prove Let's Encrypt
  staging/production behavior, public DNS propagation, or Cloudflare hooks.
- `down` follows `collect` in this procedure. Do not reverse their order if you
  want the final manifest to describe the completed run.
