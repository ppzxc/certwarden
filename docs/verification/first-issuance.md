# First issuance

## 하위 기능

- Start from empty etcd/APISIX state and run the real `run-cycle` CLI.
- Complete DNS-01 through Pebble and challtestsrv, without Cloudflare.
- Put `alpha.certwarden.test` and `beta.certwarden.test` in one Certificate and
  one APISIX SSL resource (`ssls/1`).
- Record the issued copy in `/certwarden/issued/1` before the SSL deploy and
  release `/locks/certwarden`.
- Observe a short-lived ECDSA P-384 Certificate from the APISIX serving
  endpoint, not only from internal state.

## 사용자 진입점

The user starts with no serving Certificate or issued copy, starts one Cycle
with the two-name Domain set, then connects to APISIX with each SNI. The
observable end state is:

- `cycles/cycle-1.rc` is `0` and the lock is clear.
- The served Certificate covers both names, uses P-384, and has Pebble's
  short lifetime.
- `certificates/first.json` records the serving fingerprint; `issued/1.json`
  has a positive `recorded_at`, both key/fullchain material lengths, and no
  lease.
- APISIX SSL resource `1` presents the same fingerprint and its private key is
  absent from evidence.

## 하네스 구동법

Run this complete block from the repository root in one shell. It creates a
fresh run, performs the issuance, collects evidence, and cleans up while
preserving that evidence.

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
sh tests/e2e/run.sh collect
sh tests/e2e/run.sh down
```

After `down`, verify the retained result and exact observable end state:

```sh
cat .e2e-evidence/current
jq -e '.result == "success" and .rc == 0' "$(cat .e2e-evidence/current)/features/issuance.json"
jq -e '.result == "success" and .exit_code == 0' "$(cat .e2e-evidence/current)/manifest.json"
jq -e '.state == "clear"' "$(cat .e2e-evidence/current)/locks/certwarden.json"
jq -e '.recorded_at > 0 and .key_bytes > 0 and .fullchain_bytes > 0 and .lease == 0' "$(cat .e2e-evidence/current)/issued/1.json"
cat "$(cat .e2e-evidence/current)/certificates/first.sha256"
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- Run `up` and `doctor` before `drive`; `drive` never creates the environment
  and never cleans it up.
- Do not use the Cloudflare hook, public DNS, or a real CA for this proof. The
  harness uses `dns_challtestsrv` and Pebble.
- A running container or an internal issued-copy key alone is not success. The
  served Certificate, Domain set, and fingerprint must be observed at APISIX.
- Do not run another feature's `up` concurrently. Complete `down` first; it
  removes only this run's disposable resources and preserves its evidence.
