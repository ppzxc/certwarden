# certwarden

**English** | [한국어](README.ko.md)

Certwarden is a certificate keeper across **Nodes**. It keeps one
**Certificate** for a **Domain set** on one target service. The first supported
target is an APISIX cluster with an etcd lock backend. More proxy targets, such
as Traefik, Caddy, and HAProxy, are planned.

Each **Cycle** tries to claim the **Leader** role through etcd. Only the
**Leader** issues or renews the **Certificate** through ACME DNS-01 and writes
the APISIX **SSL resource**. Certwarden stores the issued copy before
deployment. A later **Cycle** can then recover with deploy-only and does not
issue the **Certificate** again.

Only the `apisix` target is implemented and verified today. The Docker assets
are grouped by target, so each future proxy can own its image and deployment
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

The APISIX `Dockerfile` is the single image definition. `make test-image`, both
end-to-end harnesses, and the release workflow use it.

The release job builds that Dockerfile again after `verify` passes. If an
upstream base image or APK package changes, the published digest can differ from
the image that CI tested. If exact artifact identity matters, pin the
digest from the GitHub Release notes.

The Compose files have different roles:

- `docker/apisix/docker-compose.yml` is the operational template. It runs one
  **Node** per host on the host network.
- `docker/apisix/docker-compose.release.yml` overrides only the Certwarden
  service. The service then uses the published image and does not build from
  source.
- The end-to-end harnesses under `tests/e2e/` are separate, disposable test
  topologies. They have their own Compose files.

## Run one Node

The commands below target APISIX with etcd. Run them from the repository root.

1. Copy `docker/apisix/certwarden.env.example` to the untracked `.env`.
2. Set the required values in `.env`. Set at least
   `CERTWARDEN_APISIX_ADMIN_KEY`.
3. If a **Cycle** must issue, also set `CERTWARDEN_DOMAINS`, `CF_Token`, and the
   ACME settings.

To run a published release image without a source build, pin a release version.
Use the release Compose override:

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
only exact version tags and commit SHA tags. It does not publish mutable major
or latest aliases. If a tag already has a GitHub Release, the job does not
publish it again. The release notes and the job summary also show the immutable
digest.

If the GHCR package is still private, authenticate before you pull. Use a token
that has `read:packages`:

```sh
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io -u <github-user> --password-stdin
```

As an alternative, a repository owner can make the package public in the GitHub
package settings. Operators can then pull without a login.

The `pull`, `up -d`, and `run --rm certwarden` commands above prepare the
services and run one **Cycle**. To keep renewals active, schedule the one-shot
**Cycle** from host cron or a systemd timer. For example:

```sh
17 3 * * * cd /opt/certwarden && CERTWARDEN_VERSION=1.2.3 docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml -f docker/apisix/docker-compose.release.yml \
  run --rm certwarden
```

`up -d` does not start the `cycle` profile. The scheduled command must include
both Compose files and `CERTWARDEN_VERSION`.

Schedule one **Cycle** a day on each **Node**. Use a different time on each
**Node**. Each failed **Cycle** that needs issuance can place a new order, and
every **Node** adds its own attempts. Let's Encrypt issues at most
[5 **Certificate**s per 7 days for the same set of names](https://letsencrypt.org/docs/rate-limits/).

To build from a local checkout, first initialize the pinned submodule. The image
build needs `third_party/acme.sh` from it. Then build the image, start the
services, and run one **Cycle**:

```sh
git submodule update --init --recursive
docker compose --env-file .env -f docker/apisix/docker-compose.yml build certwarden
docker compose --env-file .env -f docker/apisix/docker-compose.yml up -d
docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm certwarden
```

Also schedule this **Cycle** from host cron or a systemd timer. For example:

```sh
17 3 * * * cd /opt/certwarden && docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml run --rm certwarden
```

After a change to the code or the configuration keys, you must run
`docker compose --env-file .env -f docker/apisix/docker-compose.yml build certwarden`
again. The `certwarden:node` image then matches the `.env` that is currently on
the host.

The `cycle` Compose profile keeps the one-shot Certwarden service out of
`up -d`. Each **Node** needs its own host, etcd membership, and APISIX instance.
For the configuration reference, see `docker/apisix/certwarden.env.example`.

### Bridge-networked APISIX and multi-Domain set HA

Use the bridge override when application services stay isolated on an external
Docker `backend` bridge network. An external `frontend` network must also exist.
Apply `docker/apisix/docker-compose.bridge.yml` on top of `docker-compose.yml`.
You can also apply `docker-compose.release.yml`.

The bridge override has these effects:

- APISIX joins the `frontend` and `backend` networks.
- APISIX publishes the Admin API only on `127.0.0.1:9180`.
- `etcd` binds its client port to `0.0.0.0:2379` on the host. APISIX reaches it
  through `host.docker.internal:2379`.
- `allow_admin` permits the RFC1918 bridge gateway CIDRs, and
  `admin_key_required: true` stays set.

Protect `CERTWARDEN_APISIX_ADMIN_KEY` from untrusted containers on those
bridges. On the host firewall, restrict ports `2379` and `2380` to the cluster
**Node**s.

To manage multiple independent **Domain set**s in HA across all **Node**s:

1. Put one `*.env` file for each **SSL resource** in a directory.
2. In each file, set a distinct `CERTWARDEN_DOMAINS`,
   `CERTWARDEN_ETCD_LOCK_KEY`, and `CERTWARDEN_APISIX_ADMIN_URL`.
3. Mount the directory and run `certwarden run-cycles <domain-sets-dir>`.

Certwarden runs each `.env` in an isolated child shell with `set -aeu`
(`run-cycle`). When Certwarden receives `INT` or `TERM`, it sends `TERM` to the
active child and waits for it. If hooks that block must also stop, the caller
should terminate the process group.

> [!CAUTION]
> Run staging verification only against a separate, non-serving test **SSL
> resource** and a test lock key. Reconciliation checks only `notAfter` on the
> serving **Certificate** (ADR-0006). If you change `CERTWARDEN_ACME_SERVER` from
> staging to production, Certwarden keeps a 90-day staging **Certificate** until
> the **Renewal threshold** is reached.
>
> Also obey these rules:
>
> - After the verification, delete the staging test resources.
> - If you migrate from another proxy, first load valid production
>   **Certificate**s into the live **SSL resource**s.
> - Set the production `CERTWARDEN_ACME_SERVER` on live **SSL resource**s only
>   after all **Node**s pass the cutover checks.

### Failure events

When a **Cycle** fails, Certwarden writes exactly one line in this format to
stderr:

```text
CERTWARDEN_EVENT result=failed action=renew stage=acme rc=2 domains=example.com,*.example.com
```

Configure the log collector to alert on lines that start with
`CERTWARDEN_EVENT result=failed`. A **Cycle** writes no event when it succeeds.
It also writes no event when it exits 0 because another **Cycle** already holds
the **Leader** lock.

| Key | Value |
| --- | --- |
| `result` | Always `failed` |
| `action` | `keep`, `deployed`, `issue`, or `renew`. The value is `unknown` when the **Cycle** fails before the `reconcile` stage succeeds |
| `stage` | The stage that failed, from the next table |
| `rc` | The exit code of the **Cycle** |
| `domains` | `CERTWARDEN_DOMAINS` without whitespace. The value is `unknown` when `CERTWARDEN_DOMAINS` is empty, or when the env file fails before it changes the inherited value |

| Stage | Work in that stage |
| --- | --- |
| `config` | `run-cycles` loads the env file of the **Domain set** |
| `lock` | Claim, check, or release the **Leader** lock |
| `reconcile` | Read the **SSL resource** and choose the action. A deploy-only write is also in this stage |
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
sent. It omits a field that the response does not have. It says `none` when that
request got no response.

After a DNS or validation failure, acme.sh sends more requests for cleanup. The
last response can then come from the DNS API or have status 200. For those
failures, read the messages from acme.sh or the log file.

To keep response bodies, set `CERTWARDEN_ACME_LOG_FILE` to an absolute path. Use
`/var/lib/certwarden/acme/acme.log`, which is on the persistent `acme-state`
volume. The command below prints the log. If the **Node** uses the published
image, add the release override and `CERTWARDEN_VERSION`.

```sh
docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm --no-deps \
  --entrypoint cat certwarden /var/lib/certwarden/acme/acme.log
```

- acme.sh appends its requests and responses to the file at every issuance. It
  also does this when the issuance succeeds.
- Certwarden sets the mode of the file to `0600`.
- If the file is larger than 1 MiB before acme.sh runs, Certwarden renames it to
  `<path>.1`. This replaces the previous `<path>.1`.
- If Certwarden cannot prepare the file, a **Cycle** that needs issuance fails
  before it contacts the ACME server.

> [!CAUTION]
> Check the log before you share it. The log can contain sensitive values such
> as account URLs, nonces, and the account email. acme.sh does not log the header
> that carries `CF_Token`. But acme.sh logs URLs and request bodies, and some
> other DNS hooks put their credentials there.

### Configuration keys

Certwarden reads its configuration from environment variables. Docker Compose
runs from the repository root with `--env-file .env`. It passes the values to
the one-shot Certwarden container. Keys follow these rules:

- First-party Certwarden settings use the `CERTWARDEN_` prefix and
  `UPPER_SNAKE_CASE`.
- Third-party tool keys keep their upstream names. These are `CF_Token` and
  `AUTO_UPGRADE` for acme.sh, and `ETCDCTL_*` for etcdctl.
- Keys that only the test harness uses have the separate `CW_E2E_` prefix.
- Secrets stay in the untracked `.env`. Never commit them.

Certwarden keys:

| Key | Purpose |
| --- | --- |
| `CERTWARDEN_LOCK_BACKEND` | Lock plugin (currently `etcd`) |
| `CERTWARDEN_DEPLOY_TARGET` | Deploy plugin (currently `apisix`) |
| `CERTWARDEN_DOMAINS` | Comma-separated **Domain set** names |
| `CERTWARDEN_ACME_ACCOUNT_EMAIL` | ACME account email. Issuance and renewal require it |
| `CERTWARDEN_ACME_SERVER` | ACME directory URL. There is no implicit CA default |
| `CERTWARDEN_ACME_DNS_HOOK` | acme.sh DNS hook. The default is `dns_cf` |
| `CERTWARDEN_ACME_DNS_SLEEP` | Optional acme.sh wait for DNS propagation, in seconds |
| `CERTWARDEN_ACME_CA_BUNDLE` | Optional path of a private ACME CA bundle |
| `CERTWARDEN_ACME_LOG_FILE` | Optional absolute path of an acme.sh log with response bodies. An empty value disables the log |
| `CERTWARDEN_RENEW_THRESHOLD_DAYS` | **Renewal threshold** in days. The default is `30` |
| `CERTWARDEN_ETCD_ENDPOINTS` | Comma-separated etcd endpoint URLs |
| `CERTWARDEN_ETCD_LOCK_KEY` | etcd **Leader** lock key. The default is `/locks/certwarden` |
| `CERTWARDEN_APISIX_ADMIN_URL` | APISIX Admin **SSL resource** URL |
| `CERTWARDEN_APISIX_ADMIN_KEY` | APISIX Admin key. This key is required |
| `CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS` | APISIX Admin request timeout. The default is `10` |
| `CERTWARDEN_APISIX_SNIS` | Comma-separated SNIs. If the value is empty, Certwarden uses the **Domain set** |

#### Migrate from unprefixed keys

Certwarden no longer reads unprefixed keys. Rename the existing `.env` entries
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

Two **Nodes** must not hold different **Leader** locks during the migration. To
switch an existing deployment:

1. Stop the scheduled **Cycles** on every **Node**. Wait for any in-flight
   **Cycle** to finish.
2. Update every **Node** together:

   - Rename all keys with the table above.
   - Make sure that every **Node** uses the same `CERTWARDEN_ETCD_LOCK_KEY`
     value. For example, `ETCD_LOCK_KEY=/custom/lock` must become
     `CERTWARDEN_ETCD_LOCK_KEY=/custom/lock`.
   - If the previous key was unset, leave the current key unset or set it to
     `/locks/certwarden`.
   - Do not let some **Nodes** default to `/locks/certwarden` while others still
     point to a custom key.

   Also change the scheduled `certwarden` command on each **Node**. Use the new
   Compose path and an explicit env file. For example:

   ```sh
   docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm certwarden
   ```

   If that **Node** uses the published image, add the release override and
   `CERTWARDEN_VERSION`. Verify the new cron or systemd command before you resume
   the schedules.
3. Build the Certwarden image again and switch to it together with the `.env`
   change:

   ```sh
   docker compose --env-file .env -f docker/apisix/docker-compose.yml build certwarden
   docker compose --env-file .env -f docker/apisix/docker-compose.yml up -d
   ```

   An old `certwarden:node` image does not read the new keys. It exits before it
   acquires the lock, while APISIX can still look healthy.
4. Run one manual **Cycle** on one **Node**. Make sure that its exit code and
   result match the intended keep/issue/renew action.
5. Verify the shared etcd lock and the APISIX **SSL resource**. Then resume the
   scheduled **Cycles** on all **Nodes**.

To roll back:

1. Stop the schedules on every **Node**. Wait for any in-flight **Cycle** to
   finish.
2. Revert `docker/apisix/docker-compose.yml`, the image, and the `.env` keys
   together. Do not mix old and new Compose files, images, or key names across
   **Nodes**.
3. Run one manual **Cycle**.
4. Verify the shared etcd lock and the APISIX **SSL resource**. Then resume the
   schedules.

## Releases

A push of a SemVer tag such as `1.2.3` starts `.github/workflows/release.yml`.
The tag must not have a `v` prefix and must be reachable from `main`.

1. The `verify` job makes sure that the tag is `MAJOR.MINOR.PATCH` without a `v`
   prefix. It makes sure that the tag commit is an ancestor of `main`. `make ci`
   must also pass before the workflow publishes anything.
2. The `publish` job builds `docker/apisix/Dockerfile` with Buildx. It pushes
   `ghcr.io/ppzxc/certwarden` with the exact version tag and the commit SHA tag.
   It attaches an SBOM, max-level provenance, and a registry attestation.
3. The `publish` job creates the GitHub Release. The release contains the notes
   that GitHub generates, the published image tags, and the digest.

Release runs are serialized. If a tag already has a GitHub Release, a rerun
skips the image publication. The rerun does not overwrite the immutable version,
and it does not fail on release creation.

The workflow pins its actions to commit SHAs and uses the repository
`GITHUB_TOKEN`. GHCR needs no extra registry credentials.
`tests/release_pipeline.bats` covers the release contract.
`tests/node_template.sh` renders and validates the release Compose override.

## Development

Run these commands from the repository root.

| Command | Purpose |
| --- | --- |
| `make help` | List the available targets |
| `make lint` | Run shellcheck, shfmt, checkbashisms, and hadolint |
| `make test` | Run the shell tests and the Bats tests. The local etcd integration tests are included |
| `make test-image` | Build the Docker image and verify its pinned tools |
| `make test-e2e` | Run the single-Node end-to-end test with Pebble, etcd, and APISIX |
| `make test-e2e-cluster` | Run the three-Node end-to-end test on a single host (PR core) |
| `make test-e2e-cluster-restart` | Run the cluster restart matrix |
| `make test-e2e-cluster-nightly` | Run the full nightly/manual cluster matrix |
| `make test-e2e-coverage` | Write the tiered E2E coverage report |
| `make ci` | Run lint, test, image, and both PR end-to-end checks in order |
| `make clean` | Remove `.cache` and the downloaded test tools in it |

`make test` does not require Docker. On the first run, it downloads the pinned
Bats and etcd test dependencies into `.cache`. The lint tools are also
downloaded there on demand.

`make test-image` and the end-to-end targets require Docker. Initialize the
submodules before you run the image or end-to-end checks:

```sh
git submodule update --init --recursive
```

`make` without a target shows the same help as `make help`.

### Staged end-to-end harness

`make test-e2e` runs the complete single-Node journey and then removes its own
resources. You can also run the same harness one stage at a time:

```sh
sh tests/e2e/run.sh up                  # build and start this run
sh tests/e2e/run.sh doctor               # read-only build/ownership/readiness
sh tests/e2e/run.sh drive initial-issuance
sh tests/e2e/run.sh drive renewal
sh tests/e2e/run.sh drive deploy-recovery
sh tests/e2e/run.sh collect              # refresh evidence
sh tests/e2e/run.sh down                 # remove only this run's resources
```

`drive` accepts these features. `drive all` runs them in the order of the table,
which is the dependency order.

| Feature | Aliases | Work |
| --- | --- | --- |
| `issuance` | `first-issuance`, `initial-issuance` | Issuance |
| `domain-expansion` | `domain-change` | Domain expansion |
| `renewal` | None | Renewal |
| `keep` | `keep-noop` | Keep |
| `restart-process` | `process-restart` | Process restart |
| `recreate-preserve` | `recreate`, `volume-preserve` | Recreate that preserves the volumes |
| `reinit-volumes` | `reinit`, `volume-reinit` | Reinitialization that deletes the volumes |
| `recovery` | `deploy-recovery` | Deploy-only recovery |
| `all` | None | All features above. This is the default |

`drive` never removes the environment. `up` and `down` are explicit, and only
one run is active at a time. In a shared run, run `recovery` last because it
stops Pebble and challtestsrv.

The persistence features distinguish real restart semantics:

- `keep` runs a real Cycle with a threshold that is not due, blank ACME settings,
  and the read-only Admin key. It requires no ACME call and no SSL write. The
  serving fingerprints, issued copy, SSL `update_time`, and lock must not change.
- `restart-process` uses `docker compose restart`. The container IDs, volumes,
  and state must survive a keep Cycle. A forced DNS-01 renewal then replaces the
  Certificate.
- `recreate-preserve` uses `docker compose up -d --force-recreate`. The container
  IDs change, but the volumes and state survive. A forced renewal follows.
- `reinit-volumes` deletes the volumes. It proves that the next Cycle is a fresh
  first issuance, not recovery.
- `domain-expansion` adds a second name to a Domain set that has one name. It
  proves that one SSL resource carries both SNIs.

Each run gets its own Compose project and evidence directory under
`.e2e-evidence/<run-id>/`. The evidence includes these items:

- Cycle logs and exit codes
- Serving Certificates and fingerprints
- Issued-copy metadata
- Lock state
- Doctor output
- Compose, etcd, and APISIX state
- Persistence results
- A manifest

The harness redacts or removes private key material. `down` keeps the evidence.
`make clean` removes only `.cache`, so it cannot delete evidence.

CI selects evidence and scans the copy again. CI publishes that copy only when
its security record is clean. CI uploads the published artifact whether the
end-to-end job passes or fails. CI retains test failure evidence only when that
scan is clean.

You can override the single-Node host ports for each run with these variables:

- `CW_E2E_PEBBLE_PORT`
- `CW_E2E_PEBBLE_MGMT_PORT`
- `CW_E2E_CHALLTESTSRV_DNS_PORT`
- `CW_E2E_CHALLTESTSRV_HTTP_PORT`
- `CW_E2E_ETCD_PORT`
- `CW_E2E_APISIX_ADMIN_PORT`
- `CW_E2E_APISIX_SSL_PORT`

Every published test port binds to loopback `127.0.0.1`.

### Three-Node cluster end-to-end

`make test-e2e-cluster` builds one image and runs a test-only topology. The
topology has these parts:

- Three etcd members
- Three APISIX instances that share the same `/apisix` prefix
- Three independent Certwarden contexts

Node A issues the Certificate with DNS-01 through Pebble and challtestsrv. The
test then requires all three APISIX serving endpoints to present the same Domain
set and Certificate fingerprint. The cluster doctor reports the etcd membership,
the etcd quorum, and every APISIX. The doctor is read-only.

This is a **single-host Docker Compose simulation**. It is not proof of a real
three-host deployment, host networking, or host failure. The
`docker/apisix/docker-compose.yml` file stays the operational template for one
Node per host.

```sh
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
sh tests/e2e/cluster/run.sh drive all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

`drive` accepts these features:

| Feature | Aliases |
| --- | --- |
| `contention` | `concurrent-contention`, `concurrent-cycles` |
| `keep` | `cluster-keep` |
| `issuance` | `first-issuance`, `initial-issuance` |
| `contexts` | `context-cycles` |
| `renewal` | `cluster-renewal` |
| `propagation` | `three-apisix-propagation` |
| `domain-expansion` | `domain-change` |
| `apisix-failure` | None |
| `ca-dns-failure` | None |
| `failure-recovery` | None. It runs both failure scenarios |
| `etcd-one-member-down` | None |
| `etcd-quorum-loss` | None |
| `etcd-rolling-restart` | None |
| `etcd-quorum-nightly` | None |
| `restart-matrix` | None |
| `all` | None. This is the default |

The PR path runs contention, keep, contexts, renewal, propagation, and the
one-member quorum check. Quorum loss, rolling restart, failure recovery, restart
modes, and the manual scenarios stay in the nightly/manual tier.

The harness writes evidence under `.e2e-evidence/cluster-<run-id>/`. The
evidence includes these items:

- Cycle logs and exit codes for each Node
- Serving Certificates and fingerprints for each APISIX
- Shared etcd membership, issued-copy, and lock metadata
- Scenario role and result records
- Doctor output
- A manifest with the mark `simulation: true`

The harness redacts or removes private key material before it writes the
manifest. `down` removes only the Compose project of the run and keeps the
evidence.

You can override the cluster host ports with these variables:

- `CW_E2E_ETCD1_PORT`, `CW_E2E_ETCD2_PORT`, `CW_E2E_ETCD3_PORT`
- `CW_E2E_APISIX1_ADMIN_PORT`, `CW_E2E_APISIX2_ADMIN_PORT`,
  `CW_E2E_APISIX3_ADMIN_PORT`
- `CW_E2E_APISIX1_SSL_PORT`, `CW_E2E_APISIX2_SSL_PORT`,
  `CW_E2E_APISIX3_SSL_PORT`
- The shared Pebble and challtestsrv variables

The isolated single-Node and cluster port blocks are in
[`docs/verification/README.md`](docs/verification/README.md).

#### Cluster interruption and recovery scenarios

The cluster harness also provides nightly/manual scenarios for interruption and
dependency failure. They use only external fault injection:

- Detached `docker compose run`
- `docker kill`
- Compose lifecycle actions
- Admin keys
- A test-only Admin proxy

The scenarios prove these behaviors without duplicate issuance or test-only
product hooks:

- Lock release on SIGTERM
- Lease survival after SIGKILL
- Deploy-only recovery across Nodes
- Failure before the issued copy
- Convergence after the APISIX write
- Recovery from APISIX, CA, and DNS failures
- Restart modes

```sh
sh tests/e2e/cluster/run.sh scenario <name>    # one scenario
sh tests/e2e/cluster/run.sh scenario nightly   # non-manual scenarios only
sh tests/e2e/cluster/run.sh scenario manual    # manual scenarios only
sh tests/e2e/cluster/run.sh scenario all       # every scenario
```

`scenarios/metadata.json` records the nightly/manual tier, timeout, and timing
sensitivity. `post-apisix-pre-lock-release` is timing-sensitive and therefore
manual. Scheduled runs leave it `unverified`.

The restart matrix has five modes:

- `cluster-restart-process`
- `cluster-recreate-preserve`
- `cluster-restart-simultaneous`
- `cluster-restart-ordered`
- `cluster-reinit-volumes`

For the scenario contracts and the evidence layout, see
[`tests/e2e/cluster/README.md`](tests/e2e/cluster/README.md) and
[`tests/e2e/cluster/scenarios/README.md`](tests/e2e/cluster/scenarios/README.md).

### Nightly/manual matrix and coverage

The unified `.github/workflows/e2e-nightly.yml` runs on a schedule and on
`workflow_dispatch`. This is the only nightly/manual workflow. It runs these
checks:

- Bats
- Single-Node E2E
- The #18-#21 cluster failure matrix
- The #23 restart matrix
- The #14 follow-up domain-expansion scenario

The workflow then uploads the evidence for each tier and a coverage report when
the security scan is clean. Scheduled runs exclude the timing-sensitive manual
scenario and leave it `unverified`. A manual dispatch with `tier=manual`
includes it.

Local equivalents:

```sh
make test-e2e-full              # lint, tests, single-Node, cluster nightly/manual, strict coverage
make test-e2e-cluster-nightly   # full #18-#23 cluster matrix; manual included by default
make test-e2e-cluster-restart   # #23 restart matrix only
make test-e2e-coverage          # coverage.json + coverage.md
```

`make test-e2e-full` runs these layers:

- Lint
- The contract/Bats suite
- The single-Node one-shot E2E with its isolated port block
- The cluster nightly one-shot E2E with the manual scenarios and its isolated
  port block
- Strict coverage

The target honors `CW_E2E_EVIDENCE_ROOT` and records the Bats and runner result
files under that root. It passes the captured run directories and the result
files to coverage. If a layer fails, the target still runs the remaining layers
and writes the coverage report. The target then exits with a non-zero code. The
target is not part of `make ci`.

`make test-e2e-cluster-nightly` sets `CW_E2E_NIGHTLY_INCLUDE_MANUAL=1` unless you
override it. To reproduce the scheduled selection, set it to `0`.

`make test-e2e-coverage` writes `.e2e-evidence/coverage/coverage.json` and
`coverage.md`. The report separates these groups:

- Bats
- Single Node
- Single-host cluster simulation
- Real three-host
- Cloudflare/Let's Encrypt staging

Entries that did not run are `unverified`, never `passed`. The report lists the
PR tier and the nightly/manual tier separately, with duration and timeout. The
report becomes `failed` when a tier or scenario has one of these problems:

- A failed test
- A failed final cleanup manifest
- A private-key scan that is not clean

To require execution scopes, pass `--require-executed` to
`tests/e2e/coverage.sh`. The option accepts comma-separated `bats`,
`single-node`, `cluster-pr`, `cluster-nightly`, and `cluster-manual`.

A required scope fails when any of its entries is `unverified` or `failed`. The
command writes the report before a required scope fails the command. Without the
option, the report stays informational, and `unverified` entries do not fail the
command. You cannot require blocked external tiers.

On scheduled runs and non-manual dispatch runs, the nightly workflow requires
`bats,single-node,cluster-pr,cluster-nightly`. A `tier=manual` dispatch adds
`cluster-manual`. Scheduled runs leave the manual scenario `unverified`.

Real three-host and Cloudflare/Let's Encrypt staging stay blocked or manual
gates. They are never reported as passed.

ACME protocol lifecycle features outside the implemented DNS-01 issuance and
renewal path are out of scope for this verification. Examples are:

- Revocation
- Deactivation
- Account key rollover
- External account binding
- HTTP-01
- TLS-ALPN-01
- Bad nonce handling
- Rate limit handling

## Verification skill and feature map

The canonical agent entry point is
[`.agents/skills/certwarden-verification/SKILL.md`](.agents/skills/certwarden-verification/SKILL.md).
The repository feature map, feature documents, coverage matrix, and evidence
rules are in [`docs/verification/README.md`](docs/verification/README.md). The
harness contracts are in [`tests/e2e/README.md`](tests/e2e/README.md) and
[`tests/e2e/cluster/README.md`](tests/e2e/cluster/README.md).

The skill and the harnesses prove only the single-Node and single-host cluster
simulation columns. They do **not** prove these items:

- A real three-host deployment
- Host networking
- Host failure
- Cloudflare DNS
- Public DNS propagation
- Let's Encrypt staging

Real three-host verification stays blocked until a production cluster deployment
definition exists. Cloudflare and Let's Encrypt staging stay a separate manual
gate.
