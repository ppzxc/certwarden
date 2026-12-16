# Cluster failure scenarios (nightly / manual tier)

These scenarios are **test-only, single-host simulations** of three Nodes. They
are not real three-host proof. They reuse the #16 cluster harness and drive the
real `run-cycle` CLI; fault injection is external `docker compose` lifecycle
actions only, and there are no product hooks. Assertions use read-only
Admin/etcd/serving observations. The only writes are explicit cleanup of
scenario-created SSL IDs and issued copies so a rerun starts from a known
state; cleanup is never fault injection or assertion setup.

## Entry points

```sh
# Prerequisites: the cluster is up (run.sh up).
sh tests/e2e/cluster/run.sh drive apisix-failure
sh tests/e2e/cluster/run.sh drive ca-dns-failure
# Both scenarios, in order:
sh tests/e2e/cluster/run.sh drive failure-recovery
```

Each scenario is also runnable from a staged `up` without implicit teardown.
`run.sh all` remains the PR-core cluster check and does not include these
nightly/manual scenarios. Ticket #23 owns the unified nightly/manual workflow
and aggregation; **do not add a competing workflow here**.

## Tier metadata

Every `*.sh` scenario has a sibling `*.tier.json`:

- `scenario`: the `drive` name
- `issue`: the owning GitHub issue
- `tier`: `nightly` (run by the nightly matrix)
- `manual`: `true` (also runnable on demand)
- `topology` / `simulation`: explicit single-host labeling
- `entrypoints`: exact commands
- `dependencies`, `faults`, `assertions`: coverage inputs for #23

`scenarios/*.tier.json` is the per-scenario metadata contract for #23 aggregation. Keep
the schema stable: `schema: 1`, and one metadata file per scenario script.

## Scenarios

### `apisix-failure`

1. Ensure a baseline Certificate is served identically by all three APISIXes.
2. `docker compose stop apisix2`; APISIX 2 must stop serving while APISIX 1
   and 3 keep serving the baseline.
3. Run a forced write-required Cycle on surviving Node A
   (`CERTWARDEN_RENEW_THRESHOLD_DAYS=30`); it must succeed and change the serving
   Certificate on the two survivors.
4. `docker compose restart apisix2`; wait (bounded) for its fingerprint to
   match the survivors.
5. `docker compose restart apisix1 apisix2 apisix3` with the etcd volumes
   intact; all three must serve the same Certificate again.
6. Run a keep Cycle from Node B (`CERTWARDEN_RENEW_THRESHOLD_DAYS=0`, blank ACME settings,
   read-only Admin key). It must exit 0, invoke no ACME, change no issued-copy
   or SSL state, and leave all serving fingerprints unchanged.

### `ca-dns-failure`

Runs the same failure/recovery contract twice, once for `pebble` and once for
`challtestsrv`. Pebble keeps CA accounts in memory, so it is
`docker compose pause`d rather than stopped: the CA is unreachable during the
fault, but its account state survives restore. challtestsrv is stateless and
is `docker compose stop`ped. Failure Cycles use Nodes A and C, while recovery
uses Node B, so a stale ACME account cannot masquerade as the injected
dependency failure.

1. Record baseline issued-copy/SSL/lock state and all serving fingerprints.
2. Inject the dependency fault and run a forced renew Cycle
   (`CERTWARDEN_RENEW_THRESHOLD_DAYS=30`). It must exit non-zero, and its log must show
   the injected dependency endpoint failing.
3. Assert no partial issued-copy or SSL write, exactly one issued copy and
   one SSL resource per APISIX remain, the lock is clear, and all three
   APISIXes still serve the baseline Certificate.
4. Restore the dependency (`unpause pebble` / `start challtestsrv`) and wait
   for readiness.
5. Run the next Cycle. It must succeed, record a new issued copy, and converge
   all three APISIXes on a new fingerprint. Because Pebble account state
   survives the pause, the scenario can be rerun in the same cluster.

## Evidence

Under the run's evidence directory:

- `scenarios/<scenario>/result.json`: tier, simulation label, result, cycles
- `scenarios/<scenario>/faults.jsonl`: Compose fault action/service/rc/times
- `scenarios/<scenario>/dependencies/*.json`: CA, DNS, etcd, APISIX status
- `scenarios/<scenario>/serving/*.json`: per-APISIX serving result/fingerprint
- `scenarios/<scenario>/state/*.json`: redacted issued/SSL/lock state
- `cycles/`: real `run-cycle` logs and exit codes
- `certificates/`: serving PEMs, SHA-256 fingerprints, metadata
- `issued/`, `apisix/`, `locks/`, `etcd/`: redacted read-only observations
- `security/private-key-scan.txt`: private-key scan result
- `manifest.json`: topology, simulation, ports, cycles, file hashes

Issued-copy private keys and Admin SSL private keys are never written: only
lengths and SHA-256 digests are stored. `cw_scrub_evidence` removes any file
containing a private-key block before the manifest is written. If that
happens, the scan reports `removed`, the run-level security rc stays non-zero,
and the manifest and coverage report fail; a later clean scan does not clear
the failure. Standalone `run.sh scenario` commands scrub evidence and apply
the same security gate before returning.

## Tests

- `tests/cluster_scenarios.sh`: static metadata, entrypoint, and fault-boundary
  contract.
- `tests/e2e_failure_scenarios.bats`: focused helper behavior, redaction and
  no-partial-write assertions, bounded waits, dependency/fault/result evidence.
- Live nightly/manual: `make test-e2e-cluster` prerequisites, then
  `run.sh drive failure-recovery` with the run's port block exported.

---

# Cluster contention, renewal, and etcd scenarios

These scenarios are **test-only, single-host simulations**. They drive the
real `run-cycle` CLI and observe read-only etcd, APISIX Admin, and TLS serving
endpoints. Faults use only `docker compose stop`, `start`, and `restart`; there
are no product hooks and no writes to the root Compose or product code.

Each scenario has a sidecar `.meta` file for #23's coverage aggregation:

| Key | Meaning |
| --- | --- |
| `name` | Stable scenario name used in evidence and coverage. |
| `tier` | `pr` for the PR cluster core, `nightly` for nightly/manual runs. |
| `manual` | `true` when the scenario is also valid through `workflow_dispatch`. |
| `drive` | Argument accepted by `tests/e2e/cluster/run.sh drive`. |
| `topology` | `single-host-3-node-simulation`; never real three-host proof. |
| `description` | One-line user-visible purpose. |

`tier=nightly` scenarios are **not** part of `drive all` and must not be added
to the PR job. `tier=pr` scenarios are part of `drive all`, so
`make test-e2e-cluster` runs them in the PR cluster core.

## Scenarios

| Scenario | Tier | Command |
| --- | --- | --- |
| `etcd-one-member-down` | PR + manual | `sh tests/e2e/cluster/run.sh drive etcd-one-member-down` |
| `etcd-quorum-loss` | nightly/manual | `sh tests/e2e/cluster/run.sh drive etcd-quorum-loss` |
| `etcd-rolling-restart` | nightly/manual | `sh tests/e2e/cluster/run.sh drive etcd-rolling-restart` |
| both nightly scenarios | nightly/manual | `sh tests/e2e/cluster/run.sh drive etcd-quorum-nightly` |

Run `up` and `doctor` first, then `drive`, `collect`, and `down`:

```sh
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
sh tests/e2e/cluster/run.sh drive etcd-quorum-loss
sh tests/e2e/cluster/run.sh drive etcd-rolling-restart
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

If the cluster has no issued baseline, each scenario runs the normal cluster
issuance first. In the PR `all` path the baseline already exists, so the
one-member check adds only its stop/Cycle/start work.

## Evidence

Each scenario attempt clears its previous `result.json` and matching feature
result before running, so an interrupted rerun cannot leave an old success.
Standalone `scenario` commands rewrite the manifest and apply the same sticky
private-key security gate as the full matrix.

Scenario evidence is under the run directory's `scenarios/`:

- `events.jsonl`: timestamped start/stop/restart/Cycle actions
- `<label>/quorum.json`: healthy member count, quorum possibility, per-member
  leader/reachability
- `<label>/members.json`, `<member>-health.json`, `<member>-status.json`:
  member registration, `/health`, and `endpoint status` observations
- `<label>/issued-1.json`: redacted issued-copy metadata (lengths,
  fingerprint, lease, `recorded_at`), never the private key
- `<label>/ssl-apisixN.json`: redacted SSL metadata (`update_time`,
  certificate fingerprint, SNIs, key presence)
- `<label>/admin-writes-apisixN.json` and `.log`: count and sanitized lines
  of mutating Admin requests observed in each APISIX access log
- `<label>/*.sha256` and `certificates/`: per-APISIX serving fingerprints
- `cycles/`: real `run-cycle` logs and exit codes
- `locks/certwarden.json`: lock state
- `security/private-key-scan.txt`: private-key block scan result
- `manifest.json`: `topology: single-host-3-node-simulation`,
  `simulation: true`, and file hashes

The quorum-loss scenario compares issued-copy and SSL metadata and per-APISIX
Admin write counts immediately after restore, before the recovery Cycle, so an
unchanged `recorded_at`, `update_time`, certificate fingerprint, and Admin
write count proves the failed Cycle wrote nothing. The recovery Cycle must
then renew, converge all three APISIXes, and clear the lock.
## Restart matrix (#23)

`restart-matrix.sh` holds the #23 cluster restart entry wrappers, with the
shared implementation in `restart-helpers.sh` and `restart-bodies.sh`. All
three are explicit modules sourced by `cluster/harness.sh`; the per-scenario
`*.tier.json` files name `script: restart-matrix.sh` because the scenarios are
`drive` entrypoints, not standalone `scenario` scripts.

| Scenario | Entry point | Lifecycle distinction |
| --- | --- | --- |
| `cluster-restart-process` | `run.sh drive cluster-restart-process` | `docker compose restart`; same container IDs and volumes |
| `cluster-recreate-preserve` | `run.sh drive cluster-recreate-preserve` | `--force-recreate`; new container IDs, same volumes and state |
| `cluster-restart-simultaneous` | `run.sh drive cluster-restart-simultaneous` | Full stack stopped then started together |
| `cluster-restart-ordered` | `run.sh drive cluster-restart-ordered` | etcd quorum, then APISIX, then Certwarden Cycles |
| `cluster-reinit-volumes` | `run.sh drive cluster-reinit-volumes` | `down -v`, empty state, fresh first issuance |
| `restart-matrix` | `run.sh drive restart-matrix` | All five in order, reinitialization last |

All five are nightly/manual, single-host simulations. The volume-preserving
scenarios require the issued copy, SSL resource, serving fingerprint, and
`recorded_at` to survive and then run keep Cycles that must not call ACME or
write the SSL resource. The process and volume-preserving recreate modes then
force a DNS-01 renewal and require a new fingerprint on every APISIX; their
`result.json` records `renewal_rc` and `renewed_fingerprint`. The simultaneous
and dependency-ordered modes also restart the in-memory Pebble CA, so they
prove keep/no-ACME behavior rather than post-restart ACME renewal.
`cluster-reinit-volumes` requires the old containers, volumes, SSL resource,
and issued copy to be gone before a fresh first issuance with a new
fingerprint and a strictly greater `recorded_at`.

`domain-expansion` starts with a one-name Domain set, then adds a second name
through forced DNS-01 renewal. It is a nightly/manual `drive` scenario and
requires one SSL resource with both SNIs, one issued copy, all three APISIX
endpoints on the expanded Certificate, and a clear lock. The scenario resets
its disposable SSL/issued state before starting and is run last in the nightly
matrix.

`multi-domain-ha` drives two independent Domain sets (`ssls/1` and `ssls/2`)
with separate etcd locks across all three Nodes, verifies pre-seeded keep
behavior without `/certwarden/issued/2`, and checks that renewing one SSL
resource leaves the sibling SSL resource untouched.

Evidence is under `scenarios/<name>/`: `result.json` (duration, timeout,
result, simulation label), `before/` and `after/snapshot.json` (serving
fingerprint, issued metadata, per-APISIX SSL metadata, container IDs,
volumes, lock), keep-Cycle state, Compose lifecycle logs, and events in
`scenarios/events.jsonl`. Private keys are never written.

`pr-registration.json` records the #18 PR `drive all` registration (#16
issuance/contexts/propagation plus #18 contention/keep/renewal) so coverage
does not have to infer PR scenarios from shell text.
