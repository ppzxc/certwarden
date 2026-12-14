# Certwarden verification feature map

The canonical agent entry point is the
[certwarden-verification skill](../../.agents/skills/certwarden-verification/SKILL.md).
It calls the staged single-Node harness; it does not contain a second copy of
the harness's execution logic. The harness contract lives in
[`tests/e2e/README.md`](../../tests/e2e/README.md), and executable behavior stays
in `tests/e2e/`.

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

`drive all` runs all seven registered single-Node features in dependency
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
| [Renewal](renewal.md) | `renewal` | The next due Cycle replaces the serving Certificate and fingerprint. |
| [Keep](keep.md) | `keep` | A non-due Cycle performs no ACME call and no SSL write. |
| [Deploy-only recovery](deploy-only-recovery.md) | `recovery` | After an SSL write failure and CA/DNS outage, the next Cycle deploys the issued copy without ACME. |
| [Process restart](process-restart.md) | `restart-process` | etcd/APISIX process restarts keep container IDs, volumes, Certificate, issued copy, and SSL resource. |
| [Volume-preserving recreate](volume-preserving-recreate.md) | `recreate-preserve` | Forced container recreation changes container IDs but preserves volumes and all issuance state. |
| [Volume-deleting reinitialization](volume-deleting-reinitialization.md) | `reinit-volumes` | Deleting volumes removes old state and the next Cycle is a fresh first issuance, not recovery. |

## Coverage matrix

The columns are distinct evidence tiers. A pass in one column is not a pass in
any other column. “Not in this harness” is an explicit gap, not a pass.

| Feature | Bats: ACME-free branch/contract tests | Single Node: this skill and `tests/e2e` | Single-host cluster simulation: `tests/e2e/cluster` | Real 3-host | Cloudflare / Let's Encrypt staging |
| --- | --- | --- | --- | --- | --- |
| First issuance | Cycle/issuance branch and fake Admin contracts; no live ACME | Live `drive issuance`; Pebble, DNS-01, issued copy, real APISIX serving | Separate cluster tier; see `tests/e2e/cluster/README.md`; not this single-Node run | Not proven; blocked on a production cluster deployment definition | Not proven; manual gate requiring Cloudflare and public DNS |
| Renewal | Expiry and Renewal threshold branches; no live ACME | Live `drive renewal` after issuance; serving fingerprint changes | Separate cluster tier; see `tests/e2e/cluster/README.md`; not this single-Node run | Not proven; blocked | Not proven; manual gate |
| Keep | Non-due/no-write branches; no live ACME | Live `drive keep`; no ACME and no Admin write | Separate cluster tier; see `tests/e2e/cluster/README.md`; not this single-Node run | Not proven; blocked | Not proven; manual gate |
| Deploy-only recovery | Issued-copy-before-deploy and recovery branches; no live ACME | Live `drive recovery`; CA/DNS stopped, ACME unavailable, APISIX converges | Separate cluster tier; see `tests/e2e/cluster/README.md`; not this single-Node run | Not proven; blocked | Not proven; manual gate |
| Process restart | Harness snapshot/preservation assertions only | Live `drive restart-process`; same containers and volumes, state survives | Live cluster `drive cluster-restart-process`; etcd/APISIX process restart, state survives | Not proven; blocked | Not proven; manual gate |
| Volume-preserving recreate | Harness snapshot/preservation assertions only | Live `drive recreate-preserve`; new containers, same volumes and state | Live cluster `drive cluster-recreate-preserve`; all containers replaced, volumes and state survive | Not proven; blocked | Not proven; manual gate |
| Volume-deleting reinitialization | Harness fresh-state assertions only | Live `drive reinit-volumes`; old volumes/state removed, new fingerprint and issuance time | Live cluster `drive cluster-reinit-volumes`; empty state and fresh first issuance | Not proven; blocked | Not proven; manual gate |
| Simultaneous full-stack restart | Not applicable | Not applicable | Live cluster `drive cluster-restart-simultaneous`; quorum, one fingerprint, clear lock | Not proven; blocked | Not proven; manual gate |
| Dependency-ordered restart | Not applicable | Not applicable | Live cluster `drive cluster-restart-ordered`; etcd ready, APISIX, then Certwardens | Not proven; blocked | Not proven; manual gate |

Cluster scenarios are owned and reported by the separate cluster harness, not
by this single-Node skill. A single-Node pass never marks a cluster scenario as
passed.

The single-Node skill proves only the Single Node column. It does **not** run or
prove the single-host cluster simulation, real three-host deployment, or
Cloudflare/Let's Encrypt staging. The cluster harness is explicitly a
single-host Docker Compose simulation, not a real three-host proof. Real
three-host verification remains blocked until a production cluster deployment
definition exists; copying the one-Node host template to three hosts does not
create a cluster. Cloudflare DNS, public DNS propagation, and Let's Encrypt
staging remain a separate manual gate requiring those external prerequisites.

## Evidence rules

- Every run gets its own directory under `.e2e-evidence/`; `down` does not
  remove it.
- `features/`, `cycles/`, `certificates/`, `issued/`, `locks/`, `apisix/`,
  `etcd/`, `doctor/`, `persistence/`, `up/`, and `down/` hold the observations
  listed in each feature document.
- `security/private-key-scan.txt` must say `private key scan: clean`. Admin
  responses are reduced to metadata; private-key blocks are redacted or the
  containing file is removed.
- `manifest.json` records the run, command result, Cycle results, doctor
  result, and hashes of the retained evidence.
- A successful `down/result.json` proves cleanup ran. The continued presence
  of the evidence directory and manifest proves cleanup preserved evidence.
## Nightly/manual coverage report

The unified `.github/workflows/e2e-nightly.yml` runs Bats, single-Node E2E,
the #18-#21 cluster failure matrix, and the #23 restart matrix on a schedule
and on `workflow_dispatch`. Every run uploads its evidence and a coverage
report, including failed runs.

`tests/e2e/coverage.sh` (or `make test-e2e-coverage`) writes `coverage.json`
and `coverage.md`. It consumes the PR registration, #19/#20/#23
`*.tier.json`, #20 `metadata.json`, #21 `*.meta`, and the current run
evidence. The report separates Bats, single Node, single-host cluster
simulation, real 3-host, and Cloudflare/Let's Encrypt staging. Unexecuted
entries are `unverified`, never `passed`; PR and nightly/manual tiers are
listed separately with duration and timeout.
