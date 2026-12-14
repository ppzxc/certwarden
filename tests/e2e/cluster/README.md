# Three-Node cluster E2E harness

This directory is a **test-only, single-host simulation** of three Nodes. It
is not a real three-host deployment and does not prove host networking or
host-failure behavior. The root `docker-compose.yml` remains the one-Node
host-network operational template.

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
two contexts. All published host ports are parameterized; defaults are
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
`etcd-rolling-restart`, `etcd-quorum-nightly`, and `all`. It never tears the
environment down. `up` starts the long-running services only; Certwarden
contexts run on demand through `docker compose run`.

## Scenarios

Reusable scenario modules live in `scenarios/`:

- `common.sh`: gated concurrent `run-cycle` launch, bounded fingerprint
  convergence, serving snapshots, per-scenario issued/lock/APISIX state
  evidence, and leader/keep/renew role selection.
- `contention.sh`: on empty state, starts all three Cycles together.
  Exactly one Node must issue through ACME and write; the others exit 0
  with `점유` or a later keep. The lock must be clear afterwards.
- `renewal.sh`: runs a Cycle on the third Node under renewal conditions,
  requires DNS-01 through challtestsrv, and waits until every APISIX serves
  the same new fingerprint with no old fingerprint left.

`contention` records the leader and assigns the other two Nodes to `keep`
and `renewal`, so the three roles are always distinct. `keep` runs a
different Node with `RENEW_THRESHOLD_DAYS=0`, blank ACME settings, and the
read-only Admin key, so an accidental issuance or SSL write fails closed.
It requires no ACME call, no SSL write, and no serving/issued fingerprint
change. `all` runs `contention`, `keep`, `contexts`, `renewal`,
`propagation`, and the PR-safe one-member etcd check in order.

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
block before writing the manifest. `down` removes only the run's Compose
project and preserves the evidence.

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
