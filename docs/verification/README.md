# Certwarden verification feature map

The canonical agent entry point is the
[certwarden-verification skill](../../.agents/skills/certwarden-verification/SKILL.md).
It calls the staged single-Node harness and the three-Node single-host cluster
harness; it does not contain a second copy of their execution logic. The
harness contracts live in [`tests/e2e/README.md`](../../tests/e2e/README.md)
and [`tests/e2e/cluster/README.md`](../../tests/e2e/cluster/README.md), and
executable behavior stays in `tests/e2e/`.

## Default commands

Run from the repository root in one shell. The export block is the isolated
single-Node live-acceptance port block; stop if any command fails.

```sh
git submodule update --init --recursive

export CW_E2E_PEBBLE_PORT=46400
export CW_E2E_PEBBLE_MGMT_PORT=46401
export CW_E2E_CHALLTESTSRV_DNS_PORT=48453
export CW_E2E_CHALLTESTSRV_HTTP_PORT=48455
export CW_E2E_ETCD_PORT=42779
export CW_E2E_APISIX_ADMIN_PORT=49580
export CW_E2E_APISIX_SSL_PORT=49843

sh tests/e2e/run.sh up
sh tests/e2e/run.sh doctor
sh tests/e2e/run.sh drive all
sh tests/e2e/run.sh collect
sh tests/e2e/run.sh down
```

`drive all` runs all eight registered single-Node features in dependency
order. To reproduce one feature, follow its document below, including any
prerequisites, rather than relying on another run's state. `make test-e2e` is
the one-shot `up`/`doctor`/`drive all`/`collect`/`down` equivalent. `make
lint` is the local lint gate.

After `down`, the evidence remains at the path printed by:

```sh
cat .e2e-evidence/current
cat "$(cat .e2e-evidence/current)/manifest.json"
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
```

## Feature documents

| Feature | Registered drive name | User-visible proof |
| --- | --- | --- |
| [First issuance](first-issuance.md) | `issuance` | Empty state becomes one Pebble-issued Certificate served for the whole Domain set. |
| [Domain expansion](domain-expansion.md) | `domain-expansion` | A one-domain Certificate is replaced by a two-domain Certificate and one expanded SSL resource. |
| [Renewal](renewal.md) | `renewal` | The next due Cycle replaces the serving Certificate and fingerprint. |
| [Keep](keep.md) | `keep` | A non-due Cycle performs no ACME call and no SSL write. |
| [Deploy-only recovery](deploy-only-recovery.md) | `recovery` | After an SSL write failure and CA/DNS outage, the next Cycle deploys the issued copy without ACME. |
| [Process restart](process-restart.md) | `restart-process` | etcd/APISIX process restarts keep container IDs, volumes, Certificate, issued copy, and SSL resource through a keep Cycle, then forced DNS-01 renewal replaces the Certificate. |
| [Volume-preserving recreate](volume-preserving-recreate.md) | `recreate-preserve` | Forced container recreation changes container IDs but preserves volumes and state through a keep Cycle, then forced DNS-01 renewal replaces the Certificate. |
| [Volume-deleting reinitialization](volume-deleting-reinitialization.md) | `reinit-volumes` | Deleting volumes removes old state and the next Cycle is a fresh first issuance, not recovery. |

## Cluster feature documents

The cluster map covers first issuance/propagation, domain expansion,
contention, renewal, deploy-only recovery, quorum, restart, and dependency
failure. Every cluster
feature document has the same four H2 sections as the single-Node documents:
하위 기능, 사용자 진입점, 하네스 구동법, 함정.

| Feature | Registered entrypoint | User-visible proof |
| --- | --- | --- |
| [Cluster first issuance](cluster-issuance.md) | `drive issuance` | One Node issues one Domain set Certificate; one issued copy and one SSL resource appear; all three APISIXes serve it. |
| [Cluster domain expansion](cluster-domain-expansion.md) | `drive domain-expansion` | A one-domain Certificate is replaced by a two-domain Certificate; one SSL resource and all three APISIX endpoints carry both SNIs. |
| Multi-Domain set HA (`tests/e2e/cluster/scenarios/multi-domain-ha.sh`) | `drive multi-domain-ha` | Two independent Domain sets contend concurrently with separate locks, pre-seeded SSL resources stay keep without an issued copy, and renewal rotates only the targeted SSL resource. |
| [Cluster contention](cluster-contention.md) | `drive contention` | Three Cycles start together, one leader writes, and the other Nodes keep/renew without duplicate writes. |
| [Cluster renewal](cluster-renewal.md) | `drive all` / `drive renewal` | A third Node renews through DNS-01 and all APISIXes replace the old fingerprint. |
| [Cluster deploy-only recovery](cluster-deploy-only-recovery.md) | `scenario cross-node-deploy-recovery` | A different Node deploys the shared issued copy without ACME after the writer is interrupted. |
| [Cluster quorum](cluster-quorum.md) | `drive etcd-one-member-down`, `drive etcd-quorum-loss`, `drive etcd-rolling-restart` | Quorum 2 writes, quorum loss fails before writes, and rolling restarts converge. |
| [Cluster restart matrix](cluster-restart.md) | `drive restart-matrix` | Process, recreate, simultaneous, ordered, and volume-deleting restart modes are distinguished. |
| [Cluster dependency failure](cluster-dependency-failure.md) | `drive failure-recovery` | APISIX/CA/DNS failures preserve serving and state; recovery converges all three APISIXes. |
| [Cluster Cycle interruption](cluster-cycle-interruption.md) | `scenario all` | SIGTERM/SIGKILL, lease cleanup, cross-Node deploy-only recovery, and post-write convergence are proven. |

## Cluster default commands

Run from the repository root in one shell. The export block is the isolated
cluster live-acceptance port block; stop if any command fails.

```sh
git submodule update --init --recursive

export CW_E2E_PEBBLE_PORT=35000
export CW_E2E_PEBBLE_MGMT_PORT=36000
export CW_E2E_CHALLTESTSRV_DNS_PORT=39053
export CW_E2E_CHALLTESTSRV_HTTP_PORT=39055
export CW_E2E_ETCD1_PORT=33379
export CW_E2E_ETCD2_PORT=33380
export CW_E2E_ETCD3_PORT=33381
export CW_E2E_APISIX1_ADMIN_PORT=40180
export CW_E2E_APISIX2_ADMIN_PORT=40181
export CW_E2E_APISIX3_ADMIN_PORT=40182
export CW_E2E_APISIX1_SSL_PORT=40343
export CW_E2E_APISIX2_SSL_PORT=40344
export CW_E2E_APISIX3_SSL_PORT=40345

sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
sh tests/e2e/cluster/run.sh drive all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

`drive all` runs the PR cluster core. The nightly/manual matrix is
`make test-e2e-cluster-nightly`; the restart-only entry is
`make test-e2e-cluster-restart`; coverage is `make test-e2e-coverage`. The
local full matrix is `make test-e2e-full`. It runs lint, contract/Bats tests,
single-Node E2E, cluster nightly E2E with manual scenarios included, and strict
coverage requiring all five execution scopes. Each E2E layer uses its isolated
port block and preserves evidence. If a layer fails, the target continues to
write the coverage report and exits non-zero. It is not part of `make ci`.

## Coverage matrix

The columns are distinct evidence tiers. A pass in one column is not a pass in
any other column. “Not in this harness” is an explicit gap, not a pass.

| Feature | Bats: ACME-free branch/contract tests | Single Node: this skill and `tests/e2e` | Single-host cluster simulation: `tests/e2e/cluster` | Real 3-host | Cloudflare / Let's Encrypt staging |
| --- | --- | --- | --- | --- | --- |
| First issuance | Cycle/issuance branch and fake Admin contracts; no live ACME | Live `drive issuance`; Pebble, DNS-01, issued copy, real APISIX serving | Separate cluster tier; see `tests/e2e/cluster/README.md`; not this single-Node run | Not proven; blocked on a production cluster deployment definition | Not proven; manual gate requiring Cloudflare and public DNS |
| Domain expansion | SNI/domain-set apply contracts; no live ACME | Live `drive domain-expansion`; one-domain Certificate replaced by a two-domain Certificate and one expanded SSL resource | Separate cluster tier; see `tests/e2e/cluster/README.md`; not this single-Node run | Not proven; blocked | Not proven; manual gate |
| Renewal | Expiry and Renewal threshold branches; no live ACME | Live `drive renewal` after issuance; serving fingerprint changes | Separate cluster tier; see `tests/e2e/cluster/README.md`; not this single-Node run | Not proven; blocked | Not proven; manual gate |
| Keep | Non-due/no-write branches; no live ACME | Live `drive keep`; no ACME and no Admin write | Separate cluster tier; see `tests/e2e/cluster/README.md`; not this single-Node run | Not proven; blocked | Not proven; manual gate |
| Deploy-only recovery | Issued-copy-before-deploy and recovery branches; no live ACME | Live `drive recovery`; CA/DNS stopped, ACME unavailable, APISIX converges | Separate cluster tier; see `tests/e2e/cluster/README.md`; not this single-Node run | Not proven; blocked | Not proven; manual gate |
| Process restart | Harness snapshot/preservation assertions only | Live `drive restart-process`; same containers and volumes, state survives a keep Cycle, then forced DNS-01 renewal replaces the Certificate | Live cluster `drive cluster-restart-process`; etcd/APISIX process restart, state survives, then forced DNS-01 renewal converges | Not proven; blocked | Not proven; manual gate |
| Volume-preserving recreate | Harness snapshot/preservation assertions only | Live `drive recreate-preserve`; new containers, same volumes and state through a keep Cycle, then forced DNS-01 renewal | Live cluster `drive cluster-recreate-preserve`; all containers replaced, volumes and state survive, then forced DNS-01 renewal converges | Not proven; blocked | Not proven; manual gate |
| Volume-deleting reinitialization | Harness fresh-state assertions only | Live `drive reinit-volumes`; old volumes/state removed, new fingerprint and issuance time | Live cluster `drive cluster-reinit-volumes`; empty state and fresh first issuance | Not proven; blocked | Not proven; manual gate |
| Simultaneous full-stack restart | Not applicable | Not applicable | Live cluster `drive cluster-restart-simultaneous`; quorum, one fingerprint, clear lock | Not proven; blocked | Not proven; manual gate |
| Dependency-ordered restart | Not applicable | Not applicable | Live cluster `drive cluster-restart-ordered`; etcd ready, APISIX, then Certwardens | Not proven; blocked | Not proven; manual gate |

## Cluster coverage matrix

| Cluster feature | Bats: ACME-free branch/contract tests | Single Node | Single-host cluster simulation | Real 3-host | Cloudflare / Let's Encrypt staging |
| --- | --- | --- | --- | --- | --- |
| First issuance and propagation | Cluster harness contracts only; no live ACME | Not applicable | Live `drive issuance`; one Certificate/issued copy/SSL resource and three serving endpoints | Not proven; blocked | Not proven; manual gate |
| Domain expansion | Domain-set/SNI contracts; no live ACME | Single-Node domain expansion is separate | Live `drive domain-expansion`; one SSL resource and all three APISIX endpoints carry both SNIs | Not proven; blocked | Not proven; manual gate |
| Multi-Domain set HA | Multi-Domain set/pre-seeded keep contracts; no live ACME | Not applicable | Live `drive multi-domain-ha`; two independent SSL resources, pre-seeded keep, isolated renewal | Not proven; blocked | Not proven; manual gate |
| Contention and role handoff | Concurrent launch/role/redaction contracts; no live ACME | Not applicable | Live `drive contention`, `drive keep`, `drive renewal`; one leader, non-leaders exit 0 | Not proven; blocked | Not proven; manual gate |
| Renewal | Renewal/expiry contracts; no live ACME | Single-Node renewal is separate | Live `drive all`; DNS-01 renewal and all three APISIX fingerprints change | Not proven; blocked | Not proven; manual gate |
| Deploy-only recovery | Issued-copy/fencing/Admin proxy contracts; no live ACME | Single-Node recovery is separate | Live `scenario cross-node-deploy-recovery`; different Node deploys without ACME | Not proven; blocked | Not proven; manual gate |
| Quorum and rolling restart | Quorum/Admin write/no-partial-write contracts; no live ACME | Not applicable | Live `drive etcd-one-member-down`, `drive etcd-quorum-loss`, `drive etcd-rolling-restart` | Not proven; blocked | Not proven; manual gate |
| Restart matrix | Restart/recreate/reinit contracts; no live ACME | Single-Node restart modes are separate | Live `drive restart-matrix`; process/recreate keep then renew, simultaneous/ordered keep, reinit performs fresh issuance | Not proven; blocked | Not proven; manual gate |
| APISIX/CA/DNS dependency failure | Failure/redaction/dependency contracts; no live ACME | Not applicable | Live `drive failure-recovery`; serving/state preserved and recovery converges | Not proven; blocked | Not proven; manual gate |
| Cycle interruption | Signal/lease/proxy contracts; no live ACME | Not applicable | Live `scenario all`; SIGTERM/SIGKILL, lease revocation, cross-Node recovery | Not proven; blocked | Not proven; manual gate |

Cluster scenarios are owned and reported by the separate cluster harness, not
by the single-Node skill. A single-Node pass never marks a cluster scenario as
passed. The unified skill documents both harnesses; a pass in either column is
not a pass in the other.

The skill does **not** prove a real three-host deployment, host networking,
host failure, Cloudflare, public DNS, or Let's Encrypt staging. The cluster
harness is explicitly a single-host Docker Compose simulation, not a real
three-host proof. Real three-host verification remains blocked until a
production cluster deployment definition exists; copying the one-Node host
template to three hosts does not create a cluster. Cloudflare DNS, public DNS
propagation, and Let's Encrypt staging remain a separate manual gate requiring
those external prerequisites.

## Evidence rules

- Every run gets its own directory under `.e2e-evidence/`; `down` does not
  remove it.
- `features/`, `cycles/`, `certificates/`, `issued/`, `locks/`, `apisix/`,
  `etcd/`, `doctor/`, `persistence/`, `up/`, and `down/` hold the observations
  listed in each feature document.
- `security/private-key-scan.txt` must say `private key scan: clean`. A
  `private key scan: removed` result is a failure, not a warning: the
  offending file is removed, redaction of a raw log is recorded before the
  temporary input is deleted, a run-level security rc stays non-zero, the
  manifest records `security.private_key_scan_rc`, and coverage marks the
  affected tier and scenario rows failed. Missing scan records also fail
  instead of defaulting to clean. Admin responses are reduced to metadata;
  private-key blocks are redacted or the containing file is removed.
- `manifest.json` records the run, command result, Cycle results, doctor
  result, and hashes of the retained evidence. Coverage requires a present
  run's final cleanup manifest (`command` `all`, `nightly`, `restart-matrix`,
  or `down`) to report `result: success` and `exit_code: 0` as well as a clean
  scan record; scenario rows keep `asserted_result` separate from the
  effective gated `result`.
- `coverage.sh` exits non-zero when any tier or scenario is `failed`.
  `unverified` entries alone do not fail the report unless
  `--require-executed` requires that scope. The option accepts comma-separated
  `bats`, `single-node`, `cluster-pr`, `cluster-nightly`, and
  `cluster-manual`. A required scope fails when any of its entries is
  `unverified` or `failed`. Both reports and the `.execution` scope results are
  written before the non-zero exit. Empty lists, unknown scope names, and
  blocked external tier names are usage errors. Explicit missing
  `--single-run`/`--cluster-run` paths are errors. The nightly workflow
  passes single-node and cluster job result metadata plus its generator result
  with `--nightly-result`, so failed jobs or missing evidence artifacts gate
  the corresponding layer as `failed`.
- A successful `down/result.json` proves cleanup ran. The continued presence
  of the evidence directory and manifest proves cleanup preserved evidence.
  New attempts reject non-empty existing run directories; run state operations
  are serialized, compose containers/volumes carry a generation label, and
  `down` checks the same generation and verifies resources are gone.
- CI/nightly uploads are produced by `tests/e2e/publish-evidence.sh`, which
  selects one run directory, requires its clean final security record, stages
  a sanitized copy, rescans every staged file including hidden files, and only
  then exposes the artifact tree. Raw logs are captured outside the evidence
  tree before sanitization.

## Nightly/manual coverage report

The unified `.github/workflows/e2e-nightly.yml` runs Bats, single-Node E2E,
the #18-#21 cluster failure matrix, the #23 restart matrix, and the #14
follow-up domain-expansion scenario on a schedule and on `workflow_dispatch`. Scheduled runs exclude the timing-sensitive
manual #20 scenario and leave it `unverified`; a manual dispatch with
`tier=manual` includes it. The nightly workflow requires
`bats,single-node,cluster-pr,cluster-nightly` on scheduled and non-manual
dispatch runs. A manual dispatch adds `cluster-manual`. The local
`make test-e2e-cluster-nightly` wrapper includes the manual scenario by
default unless `CW_E2E_NIGHTLY_INCLUDE_MANUAL=0` is set. Every run uploads
sanitized selected evidence through the publisher script and a coverage
report, including failed test runs whose security scan is clean. Security
failures are not published.

`make test-e2e-full` is the local full-matrix entry point. It runs lint,
contract/Bats tests, single-Node E2E, cluster nightly E2E with manual
scenarios included, and strict coverage requiring all five scopes. It uses
the isolated port block for each E2E layer and preserves evidence. The target
honors `CW_E2E_EVIDENCE_ROOT`, captures the run directories and result status
created by its own E2E layers, and passes them to the coverage CLI. When a
layer fails, the target continues through the remaining layers, writes the
coverage report, and exits non-zero. It is not part of `make ci`.

Nightly coverage requires evidence from the current workflow attempt. If a
required job artifact is missing, rerun the full workflow rather than only a
failed job.

`tests/e2e/coverage.sh` (or `make test-e2e-coverage`) writes `coverage.json`
and `coverage.md`. It consumes the PR registration, #19/#20/#23
`*.tier.json`, the #14 `domain-expansion.tier.json`, #20 `metadata.json`,
#21 `*.meta`, and the current run evidence. The report separates Bats, single Node, single-host cluster
simulation, real 3-host, and Cloudflare/Let's Encrypt staging. Unexecuted
entries are `unverified`, never `passed`; PR and nightly/manual tiers are
listed separately with duration and timeout. The coverage matrix shows the
Bats result for the ACME-free branch/contract layer; `tests/e2e/bats-coverage.json`
declares that ownership per layer and scenario, and a scenario without a
declared Bats test remains `unverified` even when the suite passes. The timing-sensitive
manual scenario remains `unverified` in a scheduled report that did not
execute it.

## Maintenance outcomes

Every skill/feature-map maintenance run ends in exactly one of these states:

- `clean`: the documented commands still match the harness, all registered
  features were exercised live, evidence is retained, and no private-key
  block was found.
- `changed`: the skill or map was updated to match a real harness or product
  behavior change. Rerun live acceptance after the edit and record the new
  evidence paths.
- `blocked`: a prerequisite is missing. Real three-host verification is
  blocked until a production cluster deployment definition exists; Cloudflare
  and Let's Encrypt staging are blocked until credentials, public DNS, and
  staging access are available. Record the attempted path and the unmet
  prerequisite; do not mark it verified.

The verification scope is the Certwarden Cycle lifecycle: Bats contract
tests, single-Node E2E, and the single-host cluster simulation across PR,
nightly, and manual tiers. Real three-host and Cloudflare/Let's Encrypt staging
remain blocked or manual gates. ACME protocol lifecycle features outside the
implemented DNS-01 issuance and renewal path, including revocation,
deactivation, account key rollover, external account binding, HTTP-01,
TLS-ALPN-01, bad nonce handling, and rate limit handling, are out of scope.
Do not report blocked or out-of-scope entries as passed.

Product regressions found during acceptance are reported separately as
product defects. Do not hide them by editing the feature map or skill. Do not
create a client-specific copy of the skill.
