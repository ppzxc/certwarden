# Cluster failure scenarios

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