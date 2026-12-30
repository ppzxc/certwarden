# certwarden

**English** | [한국어](README.ko.md)

Certwarden is a certificate keeper across **Nodes**. It keeps one
**Certificate** for a **Domain set** on one target service. The first supported
target is an APISIX cluster with an etcd lock backend; additional proxy targets
such as Traefik, Caddy, and HAProxy are planned. Each **Cycle** tries to claim
the **Leader** role through etcd; only the **Leader** issues or renews through
ACME DNS-01 and writes the APISIX **SSL resource**. The issued copy is stored
before deployment so a later **Cycle** can recover with deploy-only without
issuing again.

Only the `apisix` target is implemented and verified today. Docker assets are
grouped by target so each future proxy can own its image and deployment
template:

```text
docker/
  apisix/
    Dockerfile
    docker-compose.yml
    docker-compose.bridge.yml
    docker-compose.release.yml
    certwarden.env.example
```

The APISIX `Dockerfile` is the single image definition used by
`make test-image`, both end-to-end harnesses, and the release workflow. The
release job rebuilds that Dockerfile after `verify` passes, so upstream base
image or APK package changes can make the published digest differ from the
image tested in CI; pin the digest from the GitHub Release notes when exact
artifact identity matters. `docker/apisix/docker-compose.yml` is the one
**Node** per host, host-network operational template;
`docker/apisix/docker-compose.release.yml` overrides only the Certwarden
service to consume the published image instead of building from source. The
end-to-end harnesses under `tests/e2e/` are separate, disposable test
topologies with their own Compose files.

## Running one Node

The commands below target APISIX with etcd. Run them from the repository root.
Copy `docker/apisix/certwarden.env.example` to the untracked `.env` and fill in
the required values (at least `CERTWARDEN_APISIX_ADMIN_KEY`, plus
`CERTWARDEN_DOMAINS`, `CF_Token`, and ACME settings when a **Cycle** must
issue).

To run a published release image without building from source, pin a release
version and use the release Compose override:

```sh
export CERTWARDEN_VERSION=1.2.3
docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml \
  -f docker/apisix/docker-compose.release.yml pull certwarden
docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml \
  -f docker/apisix/docker-compose.release.yml up -d
docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml \
  -f docker/apisix/docker-compose.release.yml run --rm certwarden
```

Published images are at `ghcr.io/ppzxc/certwarden`. The release job publishes
exact version and commit SHA tags only; mutable major/latest aliases are not
published, and a tag with an existing GitHub Release is not republished. The
release notes and job summary also print the immutable digest.

If the GHCR package is still private, authenticate before pulling with a token
that has `read:packages`:

```sh
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io -u <github-user> --password-stdin
```

Repository owners can instead make the package public in GitHub package
settings so operators can pull without logging in.

The `pull`, `up -d`, and `run --rm certwarden` commands above prepare the
services and execute one **Cycle**. Schedule the one-shot **Cycle** from host
cron or a systemd timer so renewals keep running, for example:

```sh
17 3 * * * cd /opt/certwarden && CERTWARDEN_VERSION=1.2.3 docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml -f docker/apisix/docker-compose.release.yml \
  run --rm certwarden
```

`up -d` does not start the `cycle` profile; the scheduled command must include
both Compose files and `CERTWARDEN_VERSION`.

Schedule one **Cycle** a day, at a different time on each **Node**. Each failed
**Cycle** that needs issuance can place a new order, and every **Node** adds its
own attempts. Let's Encrypt issues at most
[5 **Certificate**s per 7 days for the same set of names](https://letsencrypt.org/docs/rate-limits/).

To build from a local checkout, initialize the pinned submodule so the image
build has `third_party/acme.sh`, then build/start and run one **Cycle** from
host cron or a systemd timer:

```sh
git submodule update --init --recursive
docker compose --env-file .env -f docker/apisix/docker-compose.yml build certwarden
docker compose --env-file .env -f docker/apisix/docker-compose.yml up -d
docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm certwarden
```

The scheduled source-build command is for example:

```sh
17 3 * * * cd /opt/certwarden && docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml run --rm certwarden
```

`docker compose --env-file .env -f docker/apisix/docker-compose.yml build
certwarden` is required after code or configuration-key changes so the
`certwarden:node` image matches the `.env` currently on the host. The `cycle`
Compose profile keeps the one-shot Certwarden service out of `up -d`. Each
**Node** needs its own host, etcd membership, and APISIX instance. See
`docker/apisix/certwarden.env.example` for the configuration reference.

### Bridge-networked APISIX and multi-Domain set HA

When application services stay isolated on an external Docker `backend` bridge
network alongside an external `frontend` network, layer
`docker/apisix/docker-compose.bridge.yml` over `docker-compose.yml` (and
optionally `docker-compose.release.yml`) so APISIX joins `frontend`/`backend`,
publishes Admin strictly on `127.0.0.1:9180`, reaches host `etcd` through
`host.docker.internal:2379`, and permits RFC1918 bridge gateway CIDRs in
`allow_admin` alongside `admin_key_required: true`. Protect
`CERTWARDEN_APISIX_ADMIN_KEY` from untrusted containers on those bridges, and
restrict host ports `2379` and `2380` on the firewall to the cluster **Node**s.

To manage multiple independent **Domain set**s in HA across all **Node**s,
place one `*.env` file per **SSL resource** in a directory (each with a
distinct `CERTWARDEN_DOMAINS`, `CERTWARDEN_ETCD_LOCK_KEY`, and
`CERTWARDEN_APISIX_ADMIN_URL`) and mount it to run `certwarden run-cycles
<domain-sets-dir>`. Each `.env` executes in an isolated child shell
with `set -aeu` (`run-cycle`), and `INT`/`TERM` is forwarded to the active child
as `TERM` while callers should terminate the process group if blocking hooks
must also abort.

> [!CAUTION]
> Because reconciliation checks only `notAfter` on the serving
> **Certificate** (ADR-0006), switching `CERTWARDEN_ACME_SERVER` from staging
> to production will keep a 90-day staging **Certificate** until the **Renewal
> threshold** is reached. Run staging verification only against a separate
> non-serving test **SSL resource** and test lock key, delete staging test
> resources after verification, pre-seed live **SSL resource**s with valid
> production **Certificate**s if migrating from another proxy, and enable
> production `CERTWARDEN_ACME_SERVER` on live **SSL resource**s only after all
> **Node**s pass cutover checks.

### Failure events

When a **Cycle** fails, Certwarden writes exactly one line in this format to
stderr:

```text
CERTWARDEN_EVENT result=failed action=renew stage=acme rc=2 domains=example.com,*.example.com
```

Configure the log collector to alert on lines that start with
`CERTWARDEN_EVENT result=failed`. A **Cycle** writes no event when it succeeds,
or when it exits 0 because another **Cycle** already holds the **Leader** lock.

| Key | Value |
| --- | --- |
| `result` | Always `failed` |
| `action` | `keep`, `deployed`, `issue`, or `renew`; `unknown` when the **Cycle** fails before the `reconcile` stage succeeds |
| `stage` | Stage that failed, from the next table |
| `rc` | Exit code of the **Cycle** |
| `domains` | `CERTWARDEN_DOMAINS` with all whitespace removed; `unknown` when it is empty, or when the env file fails before changing the inherited value |

| Stage | Work in that stage |
| --- | --- |
| `config` | `run-cycles` loads the env file of the **Domain set** |
| `lock` | Claim, check, or release the **Leader** lock |
| `reconcile` | Read the **SSL resource** and choose the action, including a deploy-only write |
| `acme` | Issue or renew the **Certificate** |
| `publish` | Store the issued copy and write the **SSL resource** |

A **Cycle** leaves no event when SIGKILL ends it.

### Issuance failure diagnostics

When acme.sh fails, Certwarden writes two lines to stderr before the failure
event:

```text
acme.sh failed with exit code 1
last HTTP response: status 429, content-type application/problem+json, retry-after 3600
```

The second line describes the response to the last HTTP request that acme.sh
sent. It omits a field that the response does not have, and it says `none` when
that request got no response. After a DNS or validation failure, acme.sh sends
more requests to clean up. The last response can then come from the DNS API or
have status 200, so read acme.sh's own messages or the log file for those
failures.

To keep response bodies, set `CERTWARDEN_ACME_LOG_FILE` to an absolute path. Use
`/var/lib/certwarden/acme/acme.log`, which is on the persistent `acme-state`
volume. This command prints the log. Add the release override and
`CERTWARDEN_VERSION` if the **Node** uses the published image.

```sh
docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm --no-deps \
  --entrypoint cat certwarden /var/lib/certwarden/acme/acme.log
```

- acme.sh appends its requests and responses to the file at every issuance,
  including a successful one.
- Certwarden sets the mode of the file to `0600`.
- If the file is larger than 1 MiB before acme.sh runs, Certwarden renames it to
  `<path>.1` and replaces the previous `<path>.1`.
- If Certwarden cannot prepare the file, a **Cycle** that needs issuance fails
  before it contacts the ACME server.

> [!CAUTION]
> The log can contain sensitive values such as account URLs, nonces, and the
> account email. acme.sh does not log the header that carries `CF_Token`, but it
> logs URLs and request bodies, where some other DNS hooks put their
> credentials. Check the log before you share it.

### Configuration keys

Configuration stays environment-variable based: Docker Compose is invoked with
`--env-file .env` from the repository root and passes the values to the
one-shot Certwarden container. Keys follow these rules:

- First-party Certwarden settings use the `CERTWARDEN_` prefix and
  `UPPER_SNAKE_CASE`.
- Third-party tool keys keep their upstream names: `CF_Token` and
  `AUTO_UPGRADE` for acme.sh, and `ETCDCTL_*` for etcdctl.
- Test-harness-only keys use the separate `CW_E2E_` prefix.
- Secrets stay in the untracked `.env`; never commit them.

Certwarden keys:

| Key | Purpose |
| --- | --- |
| `CERTWARDEN_LOCK_BACKEND` | Lock plugin; currently `etcd` |
| `CERTWARDEN_DEPLOY_TARGET` | Deploy plugin; currently `apisix` |
| `CERTWARDEN_DOMAINS` | Comma-separated **Domain set** names |
| `CERTWARDEN_ACME_ACCOUNT_EMAIL` | ACME account email; required for issuance or renewal |
| `CERTWARDEN_ACME_SERVER` | ACME directory URL; no implicit CA default |
| `CERTWARDEN_ACME_DNS_HOOK` | acme.sh DNS hook; defaults to `dns_cf` |
| `CERTWARDEN_ACME_DNS_SLEEP` | Optional acme.sh DNS propagation wait in seconds |
| `CERTWARDEN_ACME_CA_BUNDLE` | Optional private ACME CA bundle path |
| `CERTWARDEN_ACME_LOG_FILE` | Optional absolute path of an acme.sh log with response bodies; empty turns it off |
| `CERTWARDEN_RENEW_THRESHOLD_DAYS` | **Renewal threshold** in days; defaults to `30` |
| `CERTWARDEN_ETCD_ENDPOINTS` | Comma-separated etcd endpoint URLs |
| `CERTWARDEN_ETCD_LOCK_KEY` | etcd **Leader** lock key; defaults to `/locks/certwarden` |
| `CERTWARDEN_APISIX_ADMIN_URL` | APISIX Admin **SSL resource** URL |
| `CERTWARDEN_APISIX_ADMIN_KEY` | APISIX Admin key; required |
| `CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS` | APISIX Admin request timeout; defaults to `10` |
| `CERTWARDEN_APISIX_SNIS` | Comma-separated SNIs; empty uses the **Domain set** |

#### Migrating from unprefixed keys

Unprefixed Certwarden keys are no longer read. Rename existing `.env` entries
to the `CERTWARDEN_` names:

| Previous key | Current key |
| --- | --- |
| `LOCK_BACKEND` | `CERTWARDEN_LOCK_BACKEND` |
| `DEPLOY_TARGET` | `CERTWARDEN_DEPLOY_TARGET` |
| `DOMAINS` | `CERTWARDEN_DOMAINS` |
| `ACME_ACCOUNT_EMAIL` | `CERTWARDEN_ACME_ACCOUNT_EMAIL` |
| `ACME_SERVER` | `CERTWARDEN_ACME_SERVER` |
| `ACME_DNS_HOOK` | `CERTWARDEN_ACME_DNS_HOOK` |
| `ACME_DNS_SLEEP` | `CERTWARDEN_ACME_DNS_SLEEP` |
| `CA_BUNDLE` | `CERTWARDEN_ACME_CA_BUNDLE` |
| `RENEW_THRESHOLD_DAYS` | `CERTWARDEN_RENEW_THRESHOLD_DAYS` |
| `ETCD_ENDPOINTS` | `CERTWARDEN_ETCD_ENDPOINTS` |
| `ETCD_LOCK_KEY` | `CERTWARDEN_ETCD_LOCK_KEY` |
| `APISIX_ADMIN_URL` | `CERTWARDEN_APISIX_ADMIN_URL` |
| `APISIX_ADMIN_KEY` | `CERTWARDEN_APISIX_ADMIN_KEY` |
| `APISIX_ADMIN_TIMEOUT_SECONDS` | `CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS` |
| `APISIX_SNIS` | `CERTWARDEN_APISIX_SNIS` |

`CF_Token`, `AUTO_UPGRADE`, and `ETCDCTL_*` keep their names and need no
migration.

To switch an existing deployment without allowing two **Nodes** to hold
different **Leader** locks:

1. Stop scheduled **Cycles** on every **Node** and wait for any in-flight
   **Cycle** to finish.
2. Update every **Node** together. Rename all keys with the table above and
   make sure every **Node** uses the same `CERTWARDEN_ETCD_LOCK_KEY` value. For
   example, `ETCD_LOCK_KEY=/custom/lock` must become
   `CERTWARDEN_ETCD_LOCK_KEY=/custom/lock`; if it was unset, either leave it
   unset or explicitly set `/locks/certwarden`. Do not let some **Nodes**
   default to `/locks/certwarden` while others still point to a custom key.
   Also update each **Node**'s scheduled `certwarden` command to the new
   Compose path and explicit env file, for example:

   ```sh
   docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm certwarden
   ```

   Add the release override and `CERTWARDEN_VERSION` when that **Node** uses
   the published image, and verify the updated cron/systemd command before
   resuming schedules.
3. Rebuild and switch the Certwarden image together with the `.env` change:

   ```sh
   docker compose --env-file .env -f docker/apisix/docker-compose.yml build certwarden
   docker compose --env-file .env -f docker/apisix/docker-compose.yml up -d
   ```

   An old `certwarden:node` image does not read the new keys and exits before
   acquiring the lock while APISIX can still look healthy.
4. Run one manual **Cycle** on a **Node** and confirm its exit code and result
   match the intended keep/issue/renew action. Verify the shared etcd lock and
   APISIX **SSL resource** before resuming scheduled **Cycles** on all
   **Nodes**.
5. To roll back, stop schedules on every **Node** and wait for any in-flight
   **Cycle** to finish, then revert `docker/apisix/docker-compose.yml`, the
   image, and the `.env` keys together; do not run mixed old/new Compose files,
   images, or key names across **Nodes**. Then run one manual **Cycle** and
   verify the shared etcd lock and APISIX **SSL resource** before resuming
   schedules.

## Releases

Pushing a SemVer tag such as `1.2.3` (without a `v` prefix) that is reachable
from `main` triggers `.github/workflows/release.yml`:

1. The `verify` job confirms the tag is `MAJOR.MINOR.PATCH` without a `v`
   prefix, the tag commit is an ancestor of `main`, and `make ci` passes before
   anything is published.
2. The `publish` job builds `docker/apisix/Dockerfile` with Buildx and pushes
   `ghcr.io/ppzxc/certwarden` tagged with the exact version and commit SHA. It
   attaches SBOM, max-level provenance, and a registry attestation.
3. The job creates the GitHub Release with GitHub's generated release notes
   plus the published image tags and digest. Release runs are serialized, and a
   rerun for a tag that already has a GitHub Release skips image publication
   instead of overwriting the immutable version or failing on release
   creation.

The workflow pins its actions to commit SHAs and uses the repository
`GITHUB_TOKEN`; no extra registry credentials are needed for GHCR. The release
contract is covered by `tests/release_pipeline.bats`, and the release Compose
override is rendered and validated by `tests/node_template.sh`.

## Development

Run these commands from the repository root.

| Command | Purpose |
| --- | --- |
| `make help` | List available targets |
| `make lint` | Run shellcheck, shfmt, checkbashisms, and hadolint |
| `make test` | Run shell tests and Bats tests, including local etcd integration tests |
| `make test-image` | Build the Docker image and verify its pinned tools |
| `make test-e2e` | Run the single-Node Pebble, etcd, and APISIX end-to-end test |
| `make test-e2e-cluster` | Run the three-Node single-host cluster end-to-end test (PR core) |
| `make test-e2e-cluster-restart` | Run the cluster restart matrix |
| `make test-e2e-cluster-nightly` | Run the full nightly/manual cluster matrix |
| `make test-e2e-coverage` | Write the tiered E2E coverage report |
| `make ci` | Run lint, test, image, and both PR end-to-end checks in order |
| `make clean` | Remove `.cache`, including downloaded test tools |

`make test` does not require Docker. On the first run, it downloads the pinned
Bats and etcd test dependencies into `.cache`. Lint tools are also downloaded
there on demand.

`make test-image` and the end-to-end targets require Docker. Initialize
submodules before running the image or end-to-end checks:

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

`drive` accepts `issuance` (`first-issuance`, `initial-issuance`),
`domain-expansion` (`domain-change`), `renewal`, `keep` (`keep-noop`),
`restart-process` (`process-restart`), `recreate-preserve` (`recreate`,
`volume-preserve`), `reinit-volumes` (`reinit`, `volume-reinit`), `recovery`
(`deploy-recovery`), and `all` (the default). `drive all` runs issuance, domain
expansion, renewal, keep, process restart, volume-preserving recreate,
volume-deleting reinitialization, and deploy-only recovery in dependency order.
`drive` never tears the environment down. `up` and `down` are explicit, and
only one run is active at a time. Run `recovery` last in a shared run because it
stops Pebble and challtestsrv.

The persistence features distinguish real restart semantics:

- `keep` runs a real Cycle with a non-due threshold, blank ACME settings, and
  the read-only Admin key; it requires no ACME call, no SSL write, and unchanged
  serving fingerprints, issued copy, SSL `update_time`, and lock.
- `restart-process` uses `docker compose restart` and requires container IDs,
  volumes, and state to survive a keep Cycle before a forced DNS-01 renewal
  replaces the Certificate.
- `recreate-preserve` uses `docker compose up -d --force-recreate`; container
  IDs change while volumes and state survive, followed by a forced renewal.
- `reinit-volumes` deletes volumes and proves the next Cycle is a fresh first
  issuance, not recovery.
- `domain-expansion` adds a second name to a one-name Domain set and proves one
  SSL resource carries both SNIs.

Each run gets its own Compose project and evidence directory under
`.e2e-evidence/<run-id>/`. Evidence includes Cycle logs and exit codes,
serving Certificates and fingerprints, issued-copy metadata, lock state,
doctor output, Compose/etcd/APISIX state, persistence results, and a manifest.
Private key material is redacted or removed. `down` keeps the evidence, and
`make clean` only removes `.cache`, so it cannot delete evidence. CI publishes
a selected, rescanned evidence copy only when its security record is clean, and
uploads that published artifact whether the end-to-end job passes or fails;
test failure evidence is retained only when that scan is clean.

Single-Node host ports can be overridden per run with
`CW_E2E_PEBBLE_PORT`, `CW_E2E_PEBBLE_MGMT_PORT`,
`CW_E2E_CHALLTESTSRV_DNS_PORT`, `CW_E2E_CHALLTESTSRV_HTTP_PORT`,
`CW_E2E_ETCD_PORT`, `CW_E2E_APISIX_ADMIN_PORT`, and `CW_E2E_APISIX_SSL_PORT`.
Every published test port binds loopback `127.0.0.1`.

### Three-Node cluster end-to-end

`make test-e2e-cluster` builds one image and runs a test-only topology of
three etcd members, three APISIX instances sharing the same `/apisix` prefix,
and three independent Certwarden contexts. Node A performs DNS-01 issuance
through Pebble and challtestsrv; the test then requires all three APISIX
serving endpoints to present the same Domain set and Certificate fingerprint.
The cluster doctor reports etcd membership/quorum and every APISIX read-only.

This is a **single-host Docker Compose simulation**, not proof of a real
three-host deployment, host networking, or host failure. The
`docker/apisix/docker-compose.yml` file remains the one-Node-per-host
operational template.

```sh
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
sh tests/e2e/cluster/run.sh drive all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

`drive` accepts `contention` (`concurrent-contention`,
`concurrent-cycles`), `keep` (`cluster-keep`), `issuance` (`first-issuance`,
`initial-issuance`), `contexts` (`context-cycles`), `renewal`
(`cluster-renewal`), `propagation` (`three-apisix-propagation`),
`domain-expansion` (`domain-change`), `apisix-failure`, `ca-dns-failure`,
`failure-recovery` (both failure scenarios), `etcd-one-member-down`,
`etcd-quorum-loss`, `etcd-rolling-restart`, `etcd-quorum-nightly`,
`restart-matrix`, and `all` (the default). The PR path runs contention, keep,
contexts, renewal, propagation, and the one-member quorum check; quorum loss,
rolling restart, failure recovery, restart modes, and the manual scenarios stay
in the nightly/manual tier. Evidence is written under
`.e2e-evidence/cluster-<run-id>/` with per-Node Cycle logs and exit codes,
per-APISIX serving Certificates and fingerprints, shared etcd
membership/issued-copy/lock metadata, scenario role/result records, doctor
output, and a manifest marked `simulation: true`. Private key material is
redacted or removed before the manifest is written. `down` removes only the
run's own Compose project and keeps the evidence.

Cluster host ports can be overridden with `CW_E2E_ETCD1_PORT`,
`CW_E2E_ETCD2_PORT`, `CW_E2E_ETCD3_PORT`, `CW_E2E_APISIX1_ADMIN_PORT`,
`CW_E2E_APISIX2_ADMIN_PORT`, `CW_E2E_APISIX3_ADMIN_PORT`,
`CW_E2E_APISIX1_SSL_PORT`, `CW_E2E_APISIX2_SSL_PORT`,
`CW_E2E_APISIX3_SSL_PORT`, plus the shared Pebble and challtestsrv variables.
The isolated single-Node and cluster port blocks live in
[`docs/verification/README.md`](docs/verification/README.md).

#### Cluster interruption and recovery scenarios

The cluster harness also provides nightly/manual scenarios for interruption and
dependency failure. They use only external fault injection (detached
`docker compose run`, `docker kill`, Compose lifecycle actions, Admin keys, and
a test-only Admin proxy) to prove SIGTERM lock release, SIGKILL lease survival,
cross-Node deploy-only recovery, pre-issued-copy failure, post-APISIX-write
convergence, APISIX/CA/DNS failure recovery, and restart modes without
duplicate issuance or test-only product hooks.

```sh
sh tests/e2e/cluster/run.sh scenario <name>    # one scenario
sh tests/e2e/cluster/run.sh scenario nightly   # non-manual scenarios only
sh tests/e2e/cluster/run.sh scenario manual    # manual scenarios only
sh tests/e2e/cluster/run.sh scenario all       # every scenario
```

`scenarios/metadata.json` records nightly/manual tier, timeout, and timing
sensitivity. `post-apisix-pre-lock-release` is timing-sensitive and therefore
manual; scheduled runs leave it `unverified`. The restart matrix has five modes:
`cluster-restart-process`, `cluster-recreate-preserve`,
`cluster-restart-simultaneous`, `cluster-restart-ordered`, and
`cluster-reinit-volumes`. See
[`tests/e2e/cluster/README.md`](tests/e2e/cluster/README.md) and
[`tests/e2e/cluster/scenarios/README.md`](tests/e2e/cluster/scenarios/README.md)
for scenario contracts and evidence layout.

### Nightly/manual matrix and coverage

The unified `.github/workflows/e2e-nightly.yml` runs on a schedule and on
`workflow_dispatch`. It runs Bats, single-Node E2E, the #18-#21 cluster failure
matrix, the #23 restart matrix, and the #14 follow-up domain-expansion
scenario, then uploads per-tier evidence and a coverage report when the
security scan is clean. Scheduled runs exclude the timing-sensitive manual
scenario and leave it `unverified`; a manual dispatch with `tier=manual`
includes it. This is the only nightly/manual workflow.

Local equivalents:

```sh
make test-e2e-full              # lint, tests, single-Node, cluster nightly/manual, strict coverage
make test-e2e-cluster-nightly   # full #18-#23 cluster matrix; manual included by default
make test-e2e-cluster-restart   # #23 restart matrix only
make test-e2e-coverage          # coverage.json + coverage.md
```

`make test-e2e-full` runs lint, the contract/Bats suite, the single-Node
one-shot E2E with its isolated port block, the cluster nightly one-shot E2E
with manual scenarios included and its isolated port block, and strict
coverage. It honors `CW_E2E_EVIDENCE_ROOT`, records Bats and runner result
files under that root, and passes the captured run directories and result files
to coverage. If a layer fails, the target still runs the remaining layers and
writes the coverage report, then exits non-zero. The target is not part of
`make ci`.

`make test-e2e-cluster-nightly` sets `CW_E2E_NIGHTLY_INCLUDE_MANUAL=1` unless
overridden; set it to `0` to reproduce the scheduled selection.
`make test-e2e-coverage` writes `.e2e-evidence/coverage/coverage.json` and
`coverage.md`. The report separates Bats, single Node, single-host cluster
simulation, real three-host, and Cloudflare/Let's Encrypt staging. Unexecuted
entries are `unverified`, never `passed`; PR and nightly/manual tiers are listed
separately with duration and timeout. A tier or scenario with a failed test,
failed final cleanup manifest, or non-clean private-key scan gates the report
as `failed`.

Pass `--require-executed` to `tests/e2e/coverage.sh` to require execution
scopes. The option accepts comma-separated `bats`, `single-node`, `cluster-pr`,
`cluster-nightly`, and `cluster-manual`. The report is written before a
required scope fails the command. A required scope fails when any of its entries
is `unverified` or `failed`. Without the option, the report stays
informational and `unverified` entries do not fail the command. Blocked
external tiers cannot be required. The nightly workflow requires
`bats,single-node,cluster-pr,cluster-nightly` on scheduled and non-manual
dispatch runs. A `tier=manual` dispatch adds `cluster-manual`; scheduled runs
leave the manual scenario `unverified`.

Real three-host and Cloudflare/Let's Encrypt staging remain blocked or manual
gates and are never reported as passed. ACME protocol lifecycle features
outside the implemented DNS-01 issuance and renewal path, such as revocation,
deactivation, account key rollover, external account binding, HTTP-01,
TLS-ALPN-01, bad nonce handling, and rate limit handling, are out of scope for
this verification.

## Verification skill and feature map

The canonical agent entry point is
[`.agents/skills/certwarden-verification/SKILL.md`](.agents/skills/certwarden-verification/SKILL.md).
The repository feature map, feature documents, coverage matrix, and evidence
rules live in [`docs/verification/README.md`](docs/verification/README.md).
The harness contracts live in [`tests/e2e/README.md`](tests/e2e/README.md) and
[`tests/e2e/cluster/README.md`](tests/e2e/cluster/README.md).

The skill and harnesses prove the single-Node and single-host cluster
simulation columns only. They do **not** prove a real three-host deployment,
host networking, host failure, Cloudflare DNS, public DNS propagation, or
Let's Encrypt staging. Real three-host verification remains blocked until a
production cluster deployment definition exists; Cloudflare and Let's Encrypt
staging remain a separate manual gate.
