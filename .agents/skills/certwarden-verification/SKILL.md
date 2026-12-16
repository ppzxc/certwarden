---
name: certwarden-verification
description: Reproduce Certwarden single-Node and three-Node single-host cluster verification with the repository's Pebble, challtestsrv, etcd, and APISIX harnesses. Use when asked to run or inspect issuance, renewal, keep/no-op, deploy-only recovery, contention, quorum, restart, dependency failure, evidence collection, coverage reports, or private-key scans.
---

# Certwarden verification

Use this skill to verify the disposable single-Node and three-Node single-host
Docker Compose environments. The harnesses own all execution logic; call their
stages rather than reproducing Cycle, failure-injection, restart, or assertion
logic in a shell session.

This skill proves the single-Node column and the single-host cluster simulation
column in `docs/verification/README.md`. It does not prove a real three-host
deployment, host networking, host failure, Cloudflare, public DNS, or Let's
Encrypt staging.

## Operating rules

- Run every command from the repository root in one shell so the exports stay
  active. Stop when a command fails.
- Serialize runs. Do not run two `up` or `drive` commands concurrently and do
  not attach to an environment the harness did not create.
- `up` creates a run-specific Compose project, run state, and evidence
  directory. `down` removes only that run's Compose resources, including its
  disposable volumes, and preserves evidence.
- Keep the exact port block below for isolated live runs. The block avoids the
  host defaults and the cluster harness's fixed ports.

```sh
export CW_E2E_PEBBLE_PORT=46400
export CW_E2E_PEBBLE_MGMT_PORT=46401
export CW_E2E_CHALLTESTSRV_DNS_PORT=48453
export CW_E2E_CHALLTESTSRV_HTTP_PORT=48455
export CW_E2E_ETCD_PORT=42779
export CW_E2E_APISIX_ADMIN_PORT=49580
export CW_E2E_APISIX_SSL_PORT=49843
```

## Launch

Initialize the pinned acme.sh submodule, then build and start this run's
Pebble, challtestsrv, etcd, and APISIX services:

```sh
git submodule update --init --recursive
sh tests/e2e/run.sh up
```

Success means `up` exits 0 and the current evidence directory contains
`up/result.json` with `rc: 0` and `up.log`. The run's project and ports are
recorded in `state/env`.

## Doctor

Run the read-only build, ownership, port, authentication, and readiness checks:

```sh
sh tests/e2e/run.sh doctor
```

Success means exit 0, `doctor/doctor.rc` contains `0`, and
`doctor/doctor.txt` ends with `doctor ok`. The current `certwarden:e2e`
image ID must match the `up/build.json` recorded by `up`; a stale image
fails the build check. Doctor performs no build, start, stop, restart, exec,
or write operation.

## Drive

For the complete registered single-Node journey, run:

```sh
sh tests/e2e/run.sh drive all
```

To reproduce one feature, use its exact registered name:

```sh
sh tests/e2e/run.sh drive issuance
sh tests/e2e/run.sh drive domain-expansion
sh tests/e2e/run.sh drive renewal
sh tests/e2e/run.sh drive keep
sh tests/e2e/run.sh drive restart-process
sh tests/e2e/run.sh drive recreate-preserve
sh tests/e2e/run.sh drive reinit-volumes
sh tests/e2e/run.sh drive recovery
```

`drive` never tears the environment down. The `issuance` aliases are
`first-issuance` and `initial-issuance`; the `domain-expansion` alias is
`domain-change`; the `recovery` alias is `deploy-recovery`. The remaining
accepted aliases are `keep-noop`, `process-restart`, `recreate`,
`volume-preserve`, `reinit`, and `volume-reinit`. Run `recovery` last in a
shared run because its harness-owned failure injection stops Pebble and
challtestsrv. Use the per-feature documents
under `docs/verification/` for prerequisites and observable end states.

Each invocation writes a result file under `features/`; the persistence
features also write a `*-result.json` file under `persistence/`.

## Evidence

Refresh evidence after a drive and before cleanup:

```sh
sh tests/e2e/run.sh collect
```

Resolve the current run directory and inspect the manifest, feature results,
and private-key scan with these exact helpers:

```sh
cat .e2e-evidence/current
find "$(cat .e2e-evidence/current)" -maxdepth 2 -type f | sort
jq . "$(cat .e2e-evidence/current)/manifest.json"
jq -s . "$(cat .e2e-evidence/current)"/features/*.json
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
cat "$(cat .e2e-evidence/current)/state/env"
```

The required success evidence is:

- `manifest.json` has `result: "success"` and `exit_code: 0`.
- Every requested `features/*.json` has `result: "success"` and `rc: 0`.
- `security/private-key-scan.txt` contains `private key scan: clean`. A
  `private key scan: removed` result fails the run, manifest, and coverage;
  a missing scan record is also a failure rather than clean, and redaction of
  a raw log is sticky even after the offending file is removed;
  the security rc is sticky for that run.
- `certificates/`, `issued/`, `locks/`, `apisix/`, `etcd/`, `cycles/`, and
  `persistence/` contain the feature-specific observations described in the
  feature map.

## Cleanup

Remove only the current run's Compose resources while retaining its evidence:

```sh
sh tests/e2e/run.sh down
cat "$(cat .e2e-evidence/current)/down/result.json"
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
```

`down/result.json` must have `rc: 0`. The evidence directory and manifest must
still exist after `down`; a second `down` is a no-op. Do not run `make clean`
as a substitute: it removes `.cache`, not evidence, and does not stop the run.

## Helper commands

Show the staged CLI contract, inspect the run identity, and perform an
independent private-key check after cleanup:

```sh
sh tests/e2e/run.sh help
cat .e2e-evidence/current
cat "$(cat .e2e-evidence/current)/state/env"
if grep -R -l -E -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' "$(cat .e2e-evidence/current)"; then
  printf 'private key material found\n' >&2
else
  printf 'private-key scan: clean\n'
fi
```

Treat any grep match as a failure. The final line must be
`private-key scan: clean`; the evidence remains after `down`.

For the default one-shot CI-equivalent single-Node run, use `make test-e2e`
with the same exports. Use `make lint` for the repository shell/Docker lint
gate.

## Cluster verification

The cluster harness is a **single-host Docker Compose simulation** of three
Nodes. It is not real three-host proof. The `docker/apisix/docker-compose.yml`
file remains the one-Node host-network operational template. Use the same rules as above:
run from the repository root, stop on failure, serialize runs, and never adopt
a Compose project the harness did not create.

### Cluster port block

Keep this block in one shell for every cluster command. It avoids the
single-Node block and the cluster defaults.

```sh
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
```

### Cluster launch and doctor

```sh
git submodule update --init --recursive
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
```

`up` builds one image and starts three etcd members, waits for quorum, then
starts three APISIX instances. `doctor` is read-only and must end with
`doctor ok` and `doctor/doctor.rc` containing `0`. The build check matches the
current image ID to `up/build.json`. The Certwarden contexts are not
long-running services.

### Cluster drive

Run the PR core, which includes one etcd member down, then collect and clean:

```sh
sh tests/e2e/cluster/run.sh drive all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

Run the nightly/manual failure groups against an already staged cluster:

```sh
sh tests/e2e/cluster/run.sh drive failure-recovery
sh tests/e2e/cluster/run.sh scenario nightly   # non-manual scenarios only
sh tests/e2e/cluster/run.sh scenario manual    # manual scenarios only
sh tests/e2e/cluster/run.sh scenario all       # every scenario
sh tests/e2e/cluster/run.sh drive etcd-quorum-nightly
sh tests/e2e/cluster/run.sh drive restart-matrix
sh tests/e2e/cluster/run.sh drive domain-expansion
sh tests/e2e/cluster/run.sh drive multi-domain-ha
```

The one-shot wrappers are:

```sh
make test-e2e-cluster
make test-e2e-cluster-restart
make test-e2e-cluster-nightly
```

`drive all` is the PR core and excludes nightly/manual scenarios. `nightly`
runs the PR core, #19 failure recovery, #20 scenarios, #21 quorum matrix, #23
restart matrix, domain expansion, and `multi-domain-ha` (#38). `run.sh nightly` defaults to the
non-manual scenario group; set `CW_E2E_NIGHTLY_INCLUDE_MANUAL=1` to include
the manual timing-sensitive scenario. The local `make test-e2e-cluster-nightly`
wrapper sets that variable to `1` unless the caller overrides it. Scheduled CI
sets it to `0`; a manual `workflow_dispatch` with `tier=manual` sets it to `1`.
`drive restart-matrix` runs the five restart modes with volume-deleting
reinitialization last. The process and volume-preserving recreate modes also
force a DNS-01 renewal after their keep checks; the simultaneous and ordered
modes restart the in-memory Pebble CA, so they prove keep/no-ACME behavior
instead. Domain expansion proves a one-name Certificate is replaced by a
two-name Certificate on one SSL resource.

### Cluster evidence

Refresh evidence after a drive and inspect the current run:

```sh
sh tests/e2e/cluster/run.sh collect
cat .e2e-evidence/cluster-current
run=$(cat .e2e-evidence/cluster-current)
jq . "$run/manifest.json"
find "$run" -maxdepth 3 -type f | sort
cat "$run/security/private-key-scan.txt"
cat "$run/state/env"
```

Required evidence includes per-Node Cycle logs/rc, per-APISIX serving
fingerprints, redacted issued/SSL/lock metadata, quorum/member state,
scenario results, doctor output, and `manifest.json` with
`topology: single-host-3-node-simulation` and `simulation: true`. The final
private-key line must be `private key scan: clean`; a `removed` result fails
the run, manifest, and coverage.

### Cluster cleanup

```sh
sh tests/e2e/cluster/run.sh down
cat "$(cat .e2e-evidence/cluster-current)/down/result.json"
cat "$(cat .e2e-evidence/cluster-current)/security/private-key-scan.txt"
```

`down/result.json` must have `rc: 0`. Evidence must survive `down`; `make
clean` removes only `.cache` and does not stop the run.

### Coverage report

After single-Node and cluster runs, generate the tier report:

```sh
make test-e2e-coverage
cat .e2e-evidence/coverage/coverage.md
jq . .e2e-evidence/coverage/coverage.json
```

For the complete local in-scope matrix, run:

```sh
make test-e2e-full
cat .e2e-evidence/coverage/coverage.md
jq . .e2e-evidence/coverage/coverage.json
```

`make test-e2e-full` runs lint, contract/Bats tests, single-Node E2E, cluster
nightly E2E with manual scenarios included, and strict coverage requiring all
five execution scopes. Each E2E layer uses its isolated port block and
preserves evidence. A failed layer does not stop later layers; the target
writes the coverage report and exits non-zero. It is not part of `make ci`.

The report separates Bats, single Node, single-host cluster simulation, real
three-host, and Cloudflare/Let's Encrypt staging. Unexecuted entries are
`unverified`, never `passed`. PR and nightly/manual tiers are listed with
duration and timeout. Per-layer, per-scenario Bats ownership comes from
`tests/e2e/bats-coverage.json`; a scenario without a declared Bats test stays
`unverified` even when the Bats suite passes. A present run needs a clean
private-key scan record and a final cleanup manifest (`all`, `nightly`,
`restart-matrix`, or `down`) with `result: success`/`exit_code: 0`; scenarios
from a failed or incomplete run are effective `failed`. The nightly workflow
passes single/cluster job results and `--nightly-result` so failed jobs or
missing evidence artifacts gate their layers as `failed`.

Pass `--require-executed` to require comma-separated `bats`, `single-node`,
`cluster-pr`, `cluster-nightly`, and `cluster-manual`. A required scope fails
when any of its entries is `unverified` or `failed`. Coverage writes both
report files and `.execution` scope results before the non-zero exit. Without
the option, `unverified` entries do not fail the report. Blocked external
tiers are rejected as required scopes. The nightly workflow requires
`bats,single-node,cluster-pr,cluster-nightly` on scheduled and non-manual
dispatch runs and adds `cluster-manual` for a `tier=manual` dispatch.
Scheduled runs leave the timing-sensitive manual scenario `unverified`.

Real three-host and Cloudflare/Let's Encrypt staging remain blocked or manual
gates. ACME protocol lifecycle features outside DNS-01 issuance and renewal,
including revocation, deactivation, account key rollover, external account
binding, HTTP-01, TLS-ALPN-01, bad nonce handling, and rate limit handling,
are out of scope and must not be reported as verified.

### Maintenance outcomes

Report exactly one outcome:

- `clean`: the documented commands and observed end states still match, and
  live acceptance passes.
- `changed`: the skill or feature map was updated to match a real harness or
  product behavior change; rerun live acceptance after the edit.
- `blocked`: a prerequisite is missing, such as a production cluster
  deployment definition for real three-host or Cloudflare/public-DNS/staging
  access for Let's Encrypt staging. Record the attempted path and missing
  prerequisite; do not mark it verified.

The in-scope verification matrix is Bats, single-Node, and the single-host
cluster simulation across PR, nightly, and manual tiers. Real three-host and
Cloudflare/Let's Encrypt staging stay blocked or manual. ACME protocol
lifecycle features outside the implemented DNS-01 issuance and renewal path are
out of scope and must not be marked verified. Report product regressions
separately from documentation changes. Never create a client-specific copy of
this skill.
