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
sh tests/e2e/cluster/run.sh drive all # issue, context Cycles, propagation
sh tests/e2e/cluster/run.sh collect   # refresh evidence and manifest
sh tests/e2e/cluster/run.sh down      # remove only this run's resources
sh tests/e2e/cluster/run.sh all       # all of the above (default)
```

`drive` accepts `issuance` (`first-issuance`, `initial-issuance`), `contexts`
(`context-cycles`), `propagation` (`three-apisix-propagation`), and `all`.
It never tears the environment down. `up` starts the long-running services
only; Certwarden contexts run on demand through `docker compose run`.

## Evidence

Evidence lives under `.e2e-evidence/cluster-<run-id>/` by default, outside
`make clean`'s `.cache` scope:

- `cycles/`: per-Node `run-cycle` logs and exit codes
- `certificates/`: per-APISIX serving Certificates, fingerprints, metadata
- `issued/`: issued-copy metadata (length, fingerprint, lease, `recorded_at`)
- `locks/`, `doctor/`, `apisix/`, `etcd/`, `features/`, `up/`, `down/`
- `security/private-key-scan.txt`: private-key block scan result
- `manifest.json`: `topology: single-host-3-node-simulation`,
  `simulation: true`, all node ports, cycle results, and file hashes

`collect` reduces Admin responses to metadata, stores no issued-copy private
key, sanitizes Compose logs, and removes any file containing a private-key
block before writing the manifest. `down` removes only the run's Compose
project and preserves the evidence.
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
run cannot mistake a missed window for success.

Run one scenario (or all) against an already staged cluster:

```sh
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh scenario sigterm-active-cycle
sh tests/e2e/cluster/run.sh scenario all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

`scenarios/metadata.json` is the machine-readable input for the #23
nightly/manual matrix: issue, tier, PR eligibility, timeout, expected
duration, timing sensitivity, and fault-injection description. All #20
scenarios are non-PR. There is no competing nightly workflow in this
change.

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
scenario evidence too. `down` removes only the run's Compose project and
preserves this evidence.
