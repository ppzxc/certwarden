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
(`context-cycles`), `propagation` (`three-apisix-propagation`),
`etcd-one-member-down`, `etcd-quorum-loss`, `etcd-rolling-restart`,
`etcd-quorum-nightly` (quorum loss + rolling), and `all`. It never tears the
environment down. `up` starts the long-running services only; Certwarden
contexts run on demand through `docker compose run`.

## Failure scenarios and tiers

`scenarios/` holds reusable fault scenarios with per-scenario `.meta` files.
The PR cluster core (`make test-e2e-cluster` / `drive all`) includes the fast
`etcd-one-member-down` check: one etcd member is stopped, quorum 2 remains, a
write-required Cycle renews, and all three APISIXes keep serving. It does not
include quorum loss or the rolling matrix.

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
- `security/private-key-scan.txt`: private-key block scan result
- `manifest.json`: `topology: single-host-3-node-simulation`,
  `simulation: true`, all node ports, cycle results, and file hashes

`collect` reduces Admin responses to metadata, stores no issued-copy private
key, sanitizes Compose logs, and removes any file containing a private-key
block before writing the manifest. `down` removes only the run's Compose
project and preserves the evidence.