# Single-Node E2E harness

`run.sh` keeps the original one-shot E2E as `all` and exposes the same
journey as separate stages:

```sh
sh tests/e2e/run.sh up                 # build and start this run's Compose project
sh tests/e2e/run.sh doctor             # read-only build/ownership/port/auth/readiness
sh tests/e2e/run.sh drive all          # issuance, domain expansion, renewal, recovery, restarts
sh tests/e2e/run.sh drive issuance     # one named feature, no implicit teardown
sh tests/e2e/run.sh collect            # write evidence and the manifest
sh tests/e2e/run.sh down               # remove only this run's Compose resources
sh tests/e2e/run.sh all                # up, doctor, drive all, collect, down
```

`make test-e2e` still runs `all`. `drive` accepts `issuance`
(`first-issuance`, `initial-issuance`), `renewal`, `recovery`
(`deploy-recovery`), `keep`, `restart-process`, `recreate-preserve`,
`reinit-volumes`, `domain-expansion` (`domain-change`), and `all`. It never
tears the environment down.

The persistence scenarios prove different restart semantics:

- `keep` runs a real `run-cycle` with `CERTWARDEN_RENEW_THRESHOLD_DAYS=0`, blank ACME
  settings, and the read-only Admin key. It fails unless ACME is not invoked,
  no SSL write is attempted, the serving fingerprint, issued-copy
  `recorded_at`, APISIX SSL `update_time`, and released lock are unchanged.
  It first verifies the serving certificate and issued copy read-only; if the
  baseline cannot be read it fails without starting a write-capable issuance
  Cycle. Run `drive issuance` first.
- `restart-process` runs `docker compose restart` for etcd then APISIX. The
  container IDs must stay the same while the serving Certificate, issued copy,
  and SSL resource survive; a keep Cycle must not reissue, and a following
  forced DNS-01 renewal must replace the fingerprint.
- `recreate-preserve` runs `docker compose up -d --force-recreate` for etcd then
  APISIX. Container IDs must change while named volumes and all state survive;
  a keep Cycle must not reissue, and a following forced DNS-01 renewal must
  replace the fingerprint.
- `reinit-volumes` runs `docker compose down -v`, verifies the old containers,
  volumes, SSL resource, and issued copy are gone, starts again, and proves the
  next Cycle is a fresh first issuance with a new fingerprint and issuance time.
- `domain-expansion` starts with a one-name Domain set, then adds a second name
  through forced DNS-01 renewal and proves one SSL resource carries both SNIs.

`all` runs issuance, domain expansion, renewal, keep, process restart,
volume-preserving recreate, volume-deleting reinitialization, and deploy-only
recovery. The test etcd data lives on the named `etcd-data` volume so restarts
preserve it.

## Isolation

Each `up` creates a run ID, a Compose project named
`certwarden-e2e-<run-id>`, a unique run generation, and a per-run evidence
directory. Host ports are parameterized with `CW_E2E_*_PORT` (defaults are the
original test ports); every published port binds `127.0.0.1` only. `up`
refuses to adopt a Compose project it does not own, to replace another active
run even with an explicit run ID/directory, or to start a new attempt in a
non-empty existing evidence directory. Shared state transitions are serialized
with a lock, and Compose services/volumes carry the run generation label.
`down` only removes the project recorded in the run state, refuses a project
whose generation differs, verifies no containers or volumes remain, and fails
rather than claiming success when state is missing but compose resources still
exist. A second `down` with a matching state is a no-op. Stale scenario and
feature result files are removed when a new attempt starts.

## Evidence

Evidence lives in `.e2e-evidence/<run-id>` by default, outside `make clean`'s
`.cache` scope. Set `CW_E2E_EVIDENCE_ROOT`, `CW_E2E_STATE_DIR`,
`CW_E2E_RUN_ID`, or `CW_E2E_RUN_DIR` to relocate it. A run records:

- `cycles/`: real `run-cycle` logs and exit codes
- `certificates/`: serving Certificates, SHA-256 fingerprints, metadata
- `issued/`: issued-copy metadata (lengths, fingerprint, lease, timestamps)
- `locks/`, `doctor/`, `apisix/`, `etcd/`, `features/`, `up/`, `down/`
- `persistence/`: before/after fingerprints, issued `recorded_at`, APISIX SSL
  `update_time`, container IDs, volumes, restart/recreate/reinit logs, and
  per-scenario result JSON
- `security/private-key-scan.txt`: proof that private-key blocks were removed
- `manifest.json`: run ID, project, ports, cycle results, doctor result, and
  SHA-256 for every evidence file

Private-key blocks are redacted from logs and any file containing one is
removed before the manifest is written. Redaction itself is recorded before
raw temporary input is deleted and is a sticky failure in the run, manifest,
and coverage, even if the saved log is later clean. Raw logs are captured
outside the evidence tree and only sanitized output is written into it. APISIX
Admin responses are reduced to metadata, so neither the APISIX key nor the
issued-copy key is stored.

CI does not upload `.e2e-evidence/` directly. `publish-evidence.sh` selects one
run directory, checks its clean final security record, stages a sanitized copy
with a relative pointer, rescans every staged file including hidden files, and
only then exposes `.e2e-publish/evidence/` for the `if: always()` artifact
upload. Test-failure evidence is retained when its security scan is clean;
security failures or missing scan records are not published.

## Three-Node cluster

`tests/e2e/cluster/` is a separate test-only three-Node topology on one Docker
host: three etcd members, three APISIX instances sharing `/apisix`, and three
independent Certwarden contexts. It reuses this harness's staging, evidence,
and redaction primitives. It is explicitly a single-host simulation, not a
real three-host deployment; the `docker/apisix/docker-compose.yml` template
remains one Node.

```sh
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
sh tests/e2e/cluster/run.sh drive all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

See `cluster/README.md` and `cluster/scenarios/README.md` for topology, ports,
tiers, and evidence details.

## Cluster interruption scenarios

`cluster/scenarios/` adds issue #20 nightly/manual scenarios for SIGTERM lock
release, SIGKILL lease survival, cross-Node deploy-only recovery, pre-issued
failure, and the timing-sensitive post-APISIX-write kill window. See
`cluster/README.md` and `cluster/scenarios/metadata.json`. Run them with:

```sh
sh tests/e2e/cluster/run.sh scenario <name>
sh tests/e2e/cluster/run.sh scenario all
```

## Concurrent, renewal, and quorum scenarios

`drive all` runs concurrent contention, a different-Node keep, context
Cycles, DNS-01 renewal from a third Node, final propagation, and the PR-safe
`etcd-one-member-down` scenario: quorum 2 survives one stopped etcd member,
a write-required Cycle succeeds, and all three APISIXes keep serving.
Nightly/manual scenarios (`etcd-quorum-loss`, `etcd-rolling-restart`) are
separate `drive` entries with per-scenario `.meta` tier files; they are not in
the PR path. Scenario modules record per-Node rc/log roles, before/after
fingerprints, issued metadata, and lock state.

## Nightly matrix and coverage

The unified `.github/workflows/e2e-nightly.yml` runs on a schedule and via
`workflow_dispatch`. It runs Bats, single-Node E2E, the full #18-#21 cluster
failure matrix, the #23 restart matrix, and the #14 follow-up
`domain-expansion` scenario, then always uploads per-tier evidence and a
coverage report. It is the only nightly/manual workflow; do not add
per-ticket workflows.

Local equivalents:

```sh
make test-e2e-full              # lint, tests, single-Node, cluster nightly/manual, strict coverage
make test-e2e-cluster-nightly   # full #18-#23 cluster matrix
make test-e2e-cluster-restart   # #23 restart matrix only
make test-e2e-coverage          # coverage.json + coverage.md
```

`make test-e2e-full` runs lint, the contract/Bats suite, the single-Node E2E
with its isolated port block, the cluster nightly E2E with
`CW_E2E_NIGHTLY_INCLUDE_MANUAL=1` and its isolated port block, then strict
coverage. It honors `CW_E2E_EVIDENCE_ROOT`, writes the Bats and runner result
files under that root, and passes the captured run directories and result files
explicitly to the coverage CLI. When a layer fails, it continues through the
remaining layers and writes the report before exiting non-zero. The target is
not part of `make ci`.

`tests/e2e/coverage.sh` consumes the PR registration, #19/#20/#23
`*.tier.json`, the #14 `domain-expansion.tier.json`, #20 `metadata.json`,
#21 `*.meta`, and the current run evidence. The report separates Bats, single Node, single-host cluster
simulation, real 3-host, and Cloudflare/Let's Encrypt staging. Unexecuted
entries are `unverified`, never `passed`; PR and nightly/manual tiers are
listed separately with duration and timeout. The script exits non-zero if a
tier or scenario is `failed`; `unverified` alone does not fail the report
unless `--require-executed` requires that scope.

`--require-executed` accepts comma-separated `bats`, `single-node`,
`cluster-pr`, `cluster-nightly`, and `cluster-manual`. A required scope fails
when any entry in it is `unverified` or `failed`. Coverage still writes
`coverage.json`, `coverage.md`, and the `.execution` scope results before it
exits non-zero. Empty lists, unknown names, and blocked external tier names are
usage errors. The nightly workflow requires
`bats,single-node,cluster-pr,cluster-nightly` for scheduled and non-manual
dispatch runs and adds `cluster-manual` for a `tier=manual` dispatch.
Scheduled runs leave the timing-sensitive manual scenario `unverified`.

A present run must have a clean private-key scan record and a final cleanup
manifest (`command` `all`, `nightly`, `restart-matrix`, or `down`) with
`result: success` and `exit_code: 0`; missing records are failures, and
scenarios whose run failed security or final completion are effective `failed`
while keeping their original `asserted_result`. Explicit `--single-run` or
`--cluster-run` paths that do not exist are input errors. The nightly workflow
passes single-node and cluster job results with `--single-result`/
`--cluster-result` plus its generator result with `--nightly-result`, so a
missing artifact or failed job still gates that layer as `failed` instead of
`unverified`.

Real 3-host and Cloudflare/Let's Encrypt staging remain blocked or manual gates
and cannot be required as execution scopes. ACME protocol lifecycle features
outside DNS-01 issuance and renewal, including revocation, deactivation,
account key rollover, external account binding, HTTP-01, TLS-ALPN-01, bad
nonce handling, and rate limit handling, are out of scope for this harness.
