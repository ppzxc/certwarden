# Cluster failure scenarios (nightly / manual tier)

These scenarios are **test-only, single-host simulations** of three Nodes. They
are not real three-host proof. They reuse the #16 cluster harness and drive the
real `run-cycle` CLI; fault injection is external `docker compose` lifecycle
actions only. No product hooks, Admin writes, or etcd writes are used.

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
   (`RENEW_THRESHOLD_DAYS=30`); it must succeed and change the serving
   Certificate on the two survivors.
4. `docker compose restart apisix2`; wait (bounded) for its fingerprint to
   match the survivors.
5. `docker compose restart apisix1 apisix2 apisix3` with the etcd volumes
   intact; all three must serve the same Certificate again.
6. Run a keep Cycle from Node B (`RENEW_THRESHOLD_DAYS=0`, blank ACME settings,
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
   (`RENEW_THRESHOLD_DAYS=30`). It must exit non-zero, and its log must show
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
containing a private-key block before the manifest is written.

## Tests

- `tests/cluster_scenarios.sh`: static metadata, entrypoint, and fault-boundary
  contract.
- `tests/e2e_failure_scenarios.bats`: focused helper behavior, redaction and
  no-partial-write assertions, bounded waits, dependency/fault/result evidence.
- Live nightly/manual: `make test-e2e-cluster` prerequisites, then
  `run.sh drive failure-recovery` with the run's port block exported.
