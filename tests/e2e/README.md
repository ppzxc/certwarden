# Single-Node E2E harness

`run.sh` keeps the original one-shot E2E as `all` and exposes the same
journey as separate stages:

```sh
sh tests/e2e/run.sh up                 # build and start this run's Compose project
sh tests/e2e/run.sh doctor             # read-only build/ownership/port/auth/readiness
sh tests/e2e/run.sh drive all          # first issuance, renewal, deploy-only recovery
sh tests/e2e/run.sh drive issuance     # one named feature, no implicit teardown
sh tests/e2e/run.sh collect            # write evidence and the manifest
sh tests/e2e/run.sh down               # remove only this run's Compose resources
sh tests/e2e/run.sh all                # up, doctor, drive all, collect, down
```

`make test-e2e` still runs `all`. `drive` accepts `issuance`
(`first-issuance`, `initial-issuance`), `renewal`, `recovery`
(`deploy-recovery`), and `all`. It never tears the environment down.

## Isolation

Each `up` creates a run ID, a Compose project named
`certwarden-e2e-<run-id>`, and a per-run evidence directory. Host ports are
parameterized with `CW_E2E_*_PORT` (defaults are the original ports). `up`
refuses to adopt a Compose project it does not own, and `down` only removes
the project recorded in the run state. A second `down` is a no-op.

## Evidence

Evidence lives in `.e2e-evidence/<run-id>` by default, outside `make clean`'s
`.cache` scope. Set `CW_E2E_EVIDENCE_ROOT`, `CW_E2E_STATE_DIR`,
`CW_E2E_RUN_ID`, or `CW_E2E_RUN_DIR` to relocate it. A run records:

- `cycles/`: real `run-cycle` logs and exit codes
- `certificates/`: serving Certificates, SHA-256 fingerprints, metadata
- `issued/`: issued-copy metadata (lengths, fingerprint, lease, timestamps)
- `locks/`, `doctor/`, `apisix/`, `etcd/`, `features/`, `up/`, `down/`
- `security/private-key-scan.txt`: proof that private-key blocks were removed
- `manifest.json`: run ID, project, ports, cycle results, doctor result, and
  SHA-256 for every evidence file

Private-key blocks are redacted from logs and any file containing one is
removed before the manifest is written. APISIX Admin responses are reduced to
metadata, so neither the APISIX key nor the issued-copy key is stored.

CI uploads `.e2e-evidence/` with `if: always()`, so failed runs keep the same
evidence as successful runs.

## Three-Node cluster

`tests/e2e/cluster/` is a separate test-only three-Node topology on one Docker
host: three etcd members, three APISIX instances sharing `/apisix`, and three
independent Certwarden contexts. It reuses this harness's staging, evidence,
and redaction primitives. It is explicitly a single-host simulation, not a
real three-host deployment; the root `docker-compose.yml` remains one Node.

```sh
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
sh tests/e2e/cluster/run.sh drive all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

The PR cluster path (`make test-e2e-cluster` / `drive all`) also runs the
PR-safe `etcd-one-member-down` scenario: quorum 2 survives one stopped etcd
member, a write-required Cycle succeeds, and all three APISIXes keep serving.
Nightly/manual scenarios (`etcd-quorum-loss`, `etcd-rolling-restart`) are
separate `drive` entries with per-scenario `.meta` tier files; they are not in
the PR path.

See `cluster/README.md` and `cluster/scenarios/README.md` for topology, ports,
tiers, and evidence details.