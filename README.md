# certwarden

## Development

Run these commands from the repository root.

| Command | Purpose |
| --- | --- |
| `make help` | List available targets |
| `make lint` | Run shellcheck, shfmt, checkbashisms, and hadolint |
| `make test` | Run shell tests and Bats tests, including local etcd integration tests |
| `make test-image` | Build the Docker image and verify its pinned tools |
| `make test-e2e` | Run the single-Node Pebble, etcd, and APISIX end-to-end test |
| `make test-e2e-cluster` | Run the three-Node single-host cluster end-to-end test |
| `make ci` | Run lint, test, image, and both end-to-end checks in order |
| `make clean` | Remove `.cache`, including downloaded test tools |

`make test` does not require Docker. On the first run, it downloads the pinned
Bats and etcd test dependencies into `.cache`. Lint tools are also downloaded
there on demand.

`make test-image` and `make test-e2e` require Docker. Initialize submodules
before running the image or end-to-end checks:

```sh
git submodule update --init --recursive
```

Running `make` without a target shows the same help as `make help`.

### Staged end-to-end harness

`make test-e2e` runs the complete single-Node journey and cleans up after
itself. The same harness can be driven one stage at a time:

```sh
sh tests/e2e/run.sh up                  # build and start this run
sh tests/e2e/run.sh doctor               # read-only build/ownership/readiness
sh tests/e2e/run.sh drive initial-issuance
sh tests/e2e/run.sh drive renewal
sh tests/e2e/run.sh drive deploy-recovery
sh tests/e2e/run.sh collect              # refresh evidence
sh tests/e2e/run.sh down                 # remove only this run's resources
```

`drive` accepts `initial-issuance` (or `issuance`), `renewal`,
`deploy-recovery` (or `recovery`), and `all` (the default). It never tears the
environment down. `up` and `down` are explicit, and only one run is active at
a time.

Each run gets its own Compose project and evidence directory under
`.e2e-evidence/<run-id>/`. Evidence includes Cycle logs and exit codes,
serving Certificates and fingerprints, issued-copy metadata, lock state,
doctor output, Compose/etcd/APISIX state, and a manifest. Private key
material is redacted or removed. `down` keeps the evidence, and `make clean`
only removes `.cache`, so it cannot delete evidence. CI publishes a selected,
rescanned evidence copy only when its security record is clean, and uploads
that published artifact whether the end-to-end job passes or fails; test
failure evidence is retained only when that scan is clean.

Host ports can be overridden per run with `CW_E2E_PEBBLE_PORT`,
`CW_E2E_PEBBLE_MGMT_PORT`, `CW_E2E_CHALLTESTSRV_DNS_PORT`,
`CW_E2E_CHALLTESTSRV_HTTP_PORT`, `CW_E2E_ETCD_PORT`,
`CW_E2E_APISIX_ADMIN_PORT`, and `CW_E2E_APISIX_SSL_PORT`. Every published
test port binds loopback `127.0.0.1`.

### Three-Node cluster end-to-end

`make test-e2e-cluster` builds one image and runs a test-only topology of
three etcd members, three APISIX instances sharing the same `/apisix` prefix,
and three independent Certwarden contexts. Node A performs DNS-01 issuance
through Pebble and challtestsrv; the test then requires all three APISIX
serving endpoints to present the same Domain set and Certificate fingerprint.
The cluster doctor reports etcd membership/quorum and every APISIX read-only.

This is a **single-host Docker Compose simulation**, not proof of a real
three-host deployment, host networking, or host failure. The root
`docker-compose.yml` remains the one-Node-per-host operational template.

```sh
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
sh tests/e2e/cluster/run.sh drive all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

`drive` accepts `contention` (`concurrent-contention`), `keep`
(`cluster-keep`), `issuance` (`first-issuance`), `contexts`, `renewal`
(`cluster-renewal`), `propagation` (`three-apisix-propagation`),
`etcd-one-member-down` (PR-safe), `etcd-quorum-loss`, `etcd-rolling-restart`,
`etcd-quorum-nightly`, and `all` (the default). The PR path runs contention,
keep, contexts, renewal, propagation, and the one-member quorum check; quorum
loss and rolling restart are nightly/manual scenarios with per-scenario
`.meta` tier files. Evidence is written under
`.e2e-evidence/cluster-<run-id>/` with per-Node Cycle logs and exit codes,
per-APISIX serving Certificates and fingerprints, shared etcd
membership/issued-copy/lock metadata, scenario role/result records, doctor
output, and a manifest marked `simulation: true`. Private key material is
redacted or removed before the manifest is written. `down` removes only the
run's own Compose project and keeps the evidence.

Issue #20 adds reusable interruption/recovery scenarios under
`tests/e2e/cluster/scenarios/`. They use only external fault injection
(detached `docker compose run`, `docker kill`, Admin keys, and a test-only
Admin proxy) to prove SIGTERM lock release, SIGKILL lease survival,
cross-Node deploy-only recovery, pre-issued-copy failure, and post-APISIX
write convergence without duplicate issuance. Run one with
`sh tests/e2e/cluster/run.sh scenario <name>` or all with `scenario all`.
`scenarios/metadata.json` records nightly/manual tier, timeout, and timing
sensitivity for the #23 matrix; all are non-PR and there is no competing
nightly workflow.
