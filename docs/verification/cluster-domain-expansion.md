# Cluster domain expansion

## 하위 기능

- Start from empty state with a one-name Domain set on one Node.
- Expand the Domain set on a different Node and force a DNS-01 renewal.
- Keep one issued copy and one SSL resource while replacing the Certificate with a two-name Certificate.
- Converge all three APISIX serving endpoints on the expanded Certificate and clear the shared lock.

## 사용자 진입점

The operator changes the shared Domain set and runs a write-required Cycle on another Node. The observable end state is:

- `scenarios/domain-expansion/result.json` has `result: "success"`, `tier: "nightly"`, `topology: "single-host-3-node-simulation"`, `simulation: true`, `before_domains: ["alpha.certwarden.test"]`, and both names in `after_domains`.
- All three APISIX endpoints serve the new fingerprint and the Certificate covers both names.
- Every APISIX Admin view shows one SSL resource with `snis: ["alpha.certwarden.test", "beta.certwarden.test"]`.
- The issued copy's `fullchain_sha256` equals the expanded serving Certificate fingerprint.
- `features/domain-expansion.json` has `result: "success"` and `rc: 0`.
- `security/private-key-scan.txt` says `private key scan: clean`.

## 하네스 구동법

Run from the repository root in one shell. The scenario resets the disposable SSL/issued state before it starts and is run last by the nightly matrix:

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
sh tests/e2e/cluster/run.sh drive domain-expansion
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

`make test-e2e-cluster-nightly` runs this scenario after the restart matrix. Verify the retained evidence:

```sh
run=$(cat .e2e-evidence/cluster-current)
jq -e '.result == "success" and .rc == 0 and .tier == "nightly" and .topology == "single-host-3-node-simulation" and .simulation == true and .before_sha256 != .after_sha256 and .issued_fullchain_sha256 == .after_sha256' "$run/scenarios/domain-expansion/result.json"
jq -e '.result == "success" and .rc == 0' "$run/features/domain-expansion.json"
for n in 1 2 3; do
  jq -e '.snis == ["alpha.certwarden.test", "beta.certwarden.test"]' "$run/apisix/ssl-1-apisix$n.json"
done
cat "$run/security/private-key-scan.txt"
```

The final line must be `private key scan: clean`.

## 함정

- The initial one-domain Certificate must not already cover `beta.certwarden.test`; otherwise expansion proves nothing.
- The expansion Cycle must use DNS-01 and replace the Certificate, not only edit the SSL resource SNIs.
- All three APISIX endpoints share one SSL resource, so an extra SSL id or a stale fingerprint is a failure.
- This scenario resets shared SSL/issued state before starting. Run it last in a shared cluster or use a disposable run.
- This is a single-host simulation, not real three-host proof.
