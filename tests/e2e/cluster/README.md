# Three-Node cluster E2E harness

This directory is a **test-only, single-host simulation** of three Nodes. It
is not a real three-host deployment and does not prove host networking or
host-failure behavior. The `docker/apisix/docker-compose.yml` file remains the
one-Node host-network operational template.

## Topology

- `etcd1`, `etcd2`, `etcd3`: one three-member etcd cluster with separate data
  volumes, one initial-cluster token, and quorum.
- `apisix1`, `apisix2`, `apisix3`: three serving/Admin endpoints using the
  same etcd endpoint set and `/apisix` prefix.
- `certwarden-a`, `certwarden-b`, `certwarden-c`: independent `run-cycle`
  contexts with separate `acme-state` volumes and their own APISIX Admin URL.
  All three share the same etcd endpoint list, `/locks/certwarden` lock,
  `/certwarden/issued` namespace, and SSL resource `ssls/1`.
- `pebble` and `challtestsrv`: DNS-01 issuance without Cloudflare or public
  DNS.

The Certwarden image is built once from `certwarden-a` and reused by the other
two contexts. All published host ports are parameterized and bind `127.0.0.1`;
defaults are
`34000/35000` (Pebble), `38053/38055` (challtestsrv), `32379-32381` (etcd),
`39180-39182` (APISIX Admin), and `39443-39445` (APISIX serving).

## Stages

```sh
sh tests/e2e/cluster/run.sh up        # build once, start etcd, then APISIX
sh tests/e2e/cluster/run.sh doctor    # read-only membership/quorum/readiness
sh tests/e2e/cluster/run.sh drive all # contention, keep, contexts, renewal, propagation
sh tests/e2e/cluster/run.sh collect   # refresh evidence and manifest
sh tests/e2e/cluster/run.sh down      # remove only this run's resources
sh tests/e2e/cluster/run.sh all       # all of the above (default)
```

`drive` accepts `contention` (`concurrent-contention`,
`concurrent-cycles`), `keep` (`cluster-keep`), `issuance`
(`first-issuance`, `initial-issuance`), `contexts` (`context-cycles`),
`renewal` (`cluster-renewal`), `propagation`
(`three-apisix-propagation`), `etcd-one-member-down`, `etcd-quorum-loss`,
`etcd-rolling-restart`, `etcd-quorum-nightly`, `domain-expansion`
(`domain-change`), and `all`. It never tears the environment down. `up`
starts the long-running services only; Certwarden contexts run on demand
through `docker compose run`.

## Scenarios

Reusable scenario modules live in `scenarios/`:

- `common.sh`: gated concurrent `run-cycle` launch, bounded fingerprint
  convergence, serving snapshots, per-scenario issued/lock/APISIX state
  evidence, and leader/keep/renew role selection.
- `fingerprint.sh`: the shared serving-fingerprint lookup, convergence
  predicates, and bounded waits used by the scenario modules.
- `contention.sh`: on empty state, starts all three Cycles together.
  Exactly one Node must issue through ACME and write; the others exit 0
  with `점유` or a later keep. The lock must be clear afterwards.
- `renewal.sh`: runs a Cycle on the third Node under renewal conditions,
  requires DNS-01 through challtestsrv, and waits until every APISIX serves
  the same new fingerprint with no old fingerprint left.
- `domain-expansion.sh`: resets only the harness-owned SSL/issued IDs, adds a
  second Domain set name through forced DNS-01 renewal, and verifies one SSL
  resource, the issued copy, and all three APISIX serving endpoints.
- `restart-helpers.sh` / `restart-bodies.sh`: shared restart assertions and
  lifecycle bodies used by `restart-matrix.sh`.

`cluster/harness.sh` loads only the explicit module allowlist; executable
#20 entry scripts are never sourced by the harness.

`contention` records the leader and assigns the other two Nodes to `keep`
and `renewal`, so the three roles are always distinct. `keep` runs a
different Node with `CERTWARDEN_RENEW_THRESHOLD_DAYS=0`, blank ACME settings, and the
read-only Admin key, so an accidental issuance or SSL write fails closed.
It requires no ACME call, no SSL write, and no serving/issued fingerprint
change. `all` runs `contention`, `keep`, `contexts`, `renewal`,
`propagation`, and the PR-safe one-member etcd check in order. The
nightly/manual `domain-expansion` scenario runs separately after the restart
matrix.

## Failure scenarios and tiers

`scenarios/` also holds fault scenarios with per-scenario `.meta` files. The
PR cluster core (`make test-e2e-cluster` / `drive all`) includes the fast
`etcd-one-member-down` check: one etcd member is stopped, quorum 2 remains, a
write-required Cycle renews, and all three APISIXes keep serving. Quorum loss
and the rolling matrix stay out of the PR path.

Nightly/manual scenarios are invoked explicitly (or together through
`drive etcd-quorum-nightly`):

- `etcd-quorum-loss`: two members stop, the Cycle exits nonzero before
  ACME/issued-copy/Admin writes, the serving Certificate remains, and restored
  members converge on the next Cycle.
- `etcd-rolling-restart`: each etcd member is restarted one at a time with a
  health/quorum wait and a successful write-required Cycle after each, ending
  with one shared serving fingerprint and a clear lock.

All fault injection is external Compose `stop`/`start`/`restart`. See
`scenarios/README.md` for metadata schema and evidence layout.

## Evidence

Evidence lives under `.e2e-evidence/cluster-<run-id>/` by default, outside
`make clean`'s `.cache` scope:

- `cycles/`: per-Node `run-cycle` logs and exit codes
- `certificates/`: per-APISIX serving Certificates, fingerprints, metadata
- `issued/`: issued-copy metadata (length, fingerprint, lease, `recorded_at`)
- `locks/`, `doctor/`, `apisix/`, `etcd/`, `features/`, `up/`, `down/`
- `scenarios/contention/`: per-Node rc/log role, leader, before/after
  serving fingerprints, the keep/renew role assignment, and redacted
  `issued.json`, `lock.json`, and per-APISIX `apisixN.json` state
- `scenarios/keep/`: before/after fingerprints plus issued `recorded_at`
  and SSL `update_time` proof that a different Node wrote nothing, with the
  same redacted issued/lock/APISIX state snapshot
- `scenarios/renewal/`: before/after fingerprints proving all three APISIX
  endpoints replaced the old Certificate after DNS-01 renewal, with the
  renewed issued/lock/APISIX state snapshot
- `security/private-key-scan.txt`: private-key block scan result
- `manifest.json`: `topology: single-host-3-node-simulation`,
  `simulation: true`, all node ports, cycle results, and file hashes

`collect` reduces Admin responses to metadata, stores no issued-copy private
key, sanitizes Compose logs, and removes any file containing a private-key
block before writing the manifest. Sanitizer redaction is a sticky failure and
raw temporary logs live outside the evidence tree. Every published test port
binds `127.0.0.1` only; services and volumes carry a run-generation label, and
`down` refuses a project from another generation, verifies containers/volumes
are gone, and preserves the evidence. `publish-evidence.sh` stages only one
run directory, verifies its clean security record, rescans all staged files
including hidden files, and is the only tree CI uploads. Coverage requires the
final manifest completion and clean scan record and consumes the nightly
generator result; stale scenario results are invalidated at scenario start.
## Nightly/manual failure scenarios (#19)

`scenarios/` contains reusable failure-recovery scenarios. They are not part
of the PR-core `drive all`; ticket #23 owns the unified nightly/manual
workflow and coverage aggregation.

```sh
sh tests/e2e/cluster/run.sh drive apisix-failure
sh tests/e2e/cluster/run.sh drive ca-dns-failure
sh tests/e2e/cluster/run.sh drive failure-recovery   # both, in order
```

- `apisix-failure`: stop one APISIX while the other two keep serving, complete
  a write-required Cycle from a surviving Node, verify the restarted APISIX
  converges, restart all APISIXes with intact etcd, and prove no unnecessary
  issuance/write with a keep Cycle.
- `ca-dns-failure`: pause Pebble, then stop challtestsrv, during forced
  renew. Each failed Cycle must be non-zero with no issued-copy/SSL/lock
  change and the existing serving Certificate intact; the next Cycle after
  restore must succeed and converge all three APISIXes. Pebble is paused so
  its in-memory account state survives, and failure/recovery use different
  Nodes so a stale ACME account cannot mask the injected failure.

Each scenario has `scenarios/<name>.tier.json` metadata (`tier: nightly`,
`manual: true`, simulation label, entrypoints, faults, assertions) for #23.
Scenario evidence is under the run's `scenarios/<name>/` directory:
`result.json`, `faults.jsonl`, `dependencies/`, `serving/`, and `state/`.
It uses the same redaction and private-key scan as the rest of the run.
See `scenarios/README.md` for the full contract.

## Cycle interruption and cross-Node recovery (#20)

`scenarios/` holds reusable nightly/manual scenarios for **Cycle**
interruption and **Node**-to-**Node** **deploy-only** recovery. They use only
external fault injection: detached `docker compose run`, `docker kill`
signals, Admin keys, and a test-only Admin proxy. Product code has no
test-only interruption hooks, and the root Compose/product files are
unchanged.

| Scenario | Tier | Fault injection | Proves |
| --- | --- | --- | --- |
| `sigterm-active-cycle` | nightly | Admin proxy blocks GET, SIGTERM | Exit 143, lock released, another **Node** proceeds |
| `sigkill-lock-lease` | nightly | Admin proxy blocks GET, SIGKILL | Lease/marker survive, another **Node** reports **점유**; lease is inspected and revoked, never waited out |
| `cross-node-deploy-recovery` | nightly | Admin proxy blocks PUT after issued-copy write, SIGTERM, CA/DNS stopped | A different **Node** deploys the issued copy without ACME; all APISIXes converge |
| `pre-issued-failure` | nightly | Pebble stopped before issued-copy write | Existing issued copy and **SSL resource** stay unchanged |
| `post-apisix-pre-lock-release` | manual | Admin proxy holds PUT response after APISIX applied it, SIGKILL | A different **Node** converges without duplicate issuance |

`post-apisix-pre-lock-release` is **timing-sensitive**: the proxy makes the
post-write/pre-lock-release window observable, but the kill must land while
the Cycle is blocked. It is assigned to the manual tier so an unattended
scheduled run cannot mistake a missed window for success.

Run one scenario (or a tier group) against an already staged cluster:

```sh
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh scenario sigterm-active-cycle
sh tests/e2e/cluster/run.sh scenario nightly   # non-manual scenarios only
sh tests/e2e/cluster/run.sh scenario manual    # manual scenarios only
sh tests/e2e/cluster/run.sh scenario all        # every scenario
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

The scheduled workflow sets `CW_E2E_NIGHTLY_INCLUDE_MANUAL=0`, so
`run.sh nightly` executes the `nightly` group and leaves the manual scenario
`unverified`. A `workflow_dispatch` run with `tier=manual` sets it to `1` and
executes `scenario all`. The local `make test-e2e-cluster-nightly` wrapper
defaults to `1` for a complete manually invoked matrix; set the variable to
`0` to reproduce the scheduled selection.

`scenarios/metadata.json` is the machine-readable input for the #23
nightly/manual matrix: issue, tier, PR eligibility, timeout, expected
duration, timing sensitivity, and fault-injection description. Each #20
scenario also has a `scenarios/<name>.tier.json` file with the same
per-scenario contract used by #19 (`schema`, `entrypoints`, `faults`,
`assertions`, simulation label). All #20 scenarios are non-PR. There is no
competing nightly workflow in this change.

Scenario evidence is under `<run>/scenarios/<name>/`:

- `events.jsonl`, `scenario.json`, `result.json`: timestamps, duration,
  timeout, tier, result, and simulation label
- `cycle-*.started_at`, `*.kill-<SIGNAL>.at`, `*.finished_at`, `*.rc`:
  detached Cycle start, kill, exit time, and exit code
- `lock-*.json`, `lease-revoke-*.txt`: lock marker, lease ID/TTL, and the
  cleanup revocation (no 1200 s wait)
- `issued-*.json`: redacted issued-copy metadata only
- `ssl-*-apisix*.json`: per-APISIX serving metadata, never the private key
- `proxy-*.jsonl`, `proxy-*.out`: external Admin proxy events, without
  request bodies or Admin keys

`cycles/` also receives the per-**Node** `run-cycle` logs and exit codes, and
`manifest.json` records `simulation: true` and
`topology: single-host-3-node-simulation`. The private-key scan applies to
scenario evidence too. A `private key scan: removed` result fails the run and
coverage; `down` removes only the run's Compose project and preserves this
evidence.

## Restart matrix and nightly/manual workflow (#23)

The #23 matrix is the single owner of cluster restart coverage. It is
available as `drive restart-matrix` (or the one-shot `run.sh restart-matrix`)
and is also part of `run.sh nightly` / `make test-e2e-cluster-nightly`.

| Scenario | Tier | Lifecycle operation | Proves |
| --- | --- | --- | --- |
| `cluster-restart-process` | nightly/manual | `docker compose restart` etcd and APISIX | Container IDs and volumes stay; state survives a keep Cycle, then a forced DNS-01 renewal changes every serving fingerprint |
| `cluster-recreate-preserve` | nightly/manual | `docker compose up -d --force-recreate` | Every etcd/APISIX container is replaced while volumes and state survive; keep does no ACME, then forced DNS-01 renewal converges |
| `cluster-restart-simultaneous` | nightly/manual | Stop the full stack, then start all services together | etcd quorum, APISIX, Pebble, and challtestsrv become ready; all three Certwarden contexts keep with no ACME |
| `cluster-restart-ordered` | nightly/manual | Stop all, start etcd and wait for quorum, start APISIX, then run Certwardens | Dependency-ordered restart reaches the same final state; keep Cycles do no ACME |
| `cluster-reinit-volumes` | nightly/manual | `docker compose down -v --remove-orphans`, then start again | Empty state, fresh first issuance, new fingerprint and later `recorded_at` |

Each restart scenario writes `scenarios/<name>/result.json` with
`duration_seconds`, `timeout_seconds`, and its `before`/`after` snapshots.
`scenarios/restart-matrix.tier.json` is the aggregate registration; each
scenario also has a `*.tier.json` with `script: restart-matrix.sh`, the
shared implementation module. `cluster-reinit-volumes` runs last in the
matrix because it intentionally destroys the run's disposable volumes.

The unified workflow `.github/workflows/e2e-nightly.yml` runs on a schedule
and `workflow_dispatch`. It runs Bats, single-Node E2E, the #18 PR core,
#19 `failure-recovery`, the #20 `nightly` scenario group, #21
`etcd-quorum-nightly`, #23 `restart-matrix`, and the #14 follow-up
`domain-expansion`. Scheduled runs leave the manual timing-sensitive scenario
unexecuted/`unverified`; a manual dispatch with `tier=manual` includes it
through `scenario all`. The workflow always uploads per-tier evidence and a
coverage report. There is no per-ticket workflow.

## Coverage report

`tests/e2e/coverage.sh` consumes `pr-registration.json`, #19/#20/#23
`*.tier.json`, #20 `metadata.json`, and #21 `*.meta` plus the current run
evidence. It writes `coverage.json` and `coverage.md`; present runs require
clean private-key records and a successful final cleanup manifest, and the
nightly workflow passes single/cluster job results and `--nightly-result` so
a failed or missing artifact gates the layer as `failed`:

```sh
sh tests/e2e/coverage.sh \
  --evidence-root /tmp/opencode/certwarden-spec14/evidence-23 \
  --output-dir /tmp/opencode/certwarden-spec14/evidence-23/coverage \
  --tier nightly --duration-seconds 1234 --timeout-seconds 5400
```

The report separates Bats, single Node, single-host cluster simulation, real
3-host, and Cloudflare/Let's Encrypt staging. Unexecuted scenarios are
`unverified`, never `passed`. PR and nightly/manual scenarios are listed
separately, with duration and timeout. `make test-e2e-coverage` runs the
aggregator against the default evidence root.

The report CLI accepts `--require-executed` with comma-separated `bats`,
`single-node`, `cluster-pr`, `cluster-nightly`, and `cluster-manual`. A
required scope fails the command when any entry in it is `unverified` or
`failed`. Both report files and the `.execution` scope results are written
before the non-zero exit. Without the option, `unverified` entries do not fail
the report. Blocked external tiers remain `unverified` and are rejected as
required scopes. The nightly workflow requires
`bats,single-node,cluster-pr,cluster-nightly` for scheduled and non-manual
dispatch runs and adds `cluster-manual` for a manual dispatch.

`make test-e2e-full` runs lint, contract/Bats tests, single-Node E2E, cluster
nightly E2E with manual scenarios included, and strict coverage requiring all
five scopes. Each E2E layer uses its isolated port block and preserves
evidence. The target continues through a failed layer to generate the report
and exits non-zero. It is not part of `make ci`.
