---
name: certwarden-verification
description: Reproduce Certwarden single-Node verification with the repository's Pebble, challtestsrv, etcd, and APISIX harness. Use when asked to run or inspect first issuance, renewal, keep/no-op, deploy-only recovery, process restart, volume-preserving recreate, volume-deleting reinitialization, evidence collection, or private-key scans.
---

# Certwarden single-Node verification

Use this skill to verify the disposable single-Node Docker Compose environment.
The harness owns all execution logic; call its stages rather than reproducing
Cycle, failure-injection, restart, or assertion logic in a shell session.

This skill proves only the single-Node column in
`docs/verification/README.md`. It does not prove the single-host cluster
simulation, a real three-host deployment, Cloudflare, public DNS, or Let's
Encrypt staging.

## Operating rules

- Run every command from the repository root in one shell so the exports stay
  active. Stop when a command fails.
- Serialize runs. Do not run two `up` or `drive` commands concurrently and do
  not attach to an environment the harness did not create.
- `up` creates a run-specific Compose project, run state, and evidence
  directory. `down` removes only that run's Compose resources, including its
  disposable volumes, and preserves evidence.
- Keep the exact port block below for isolated live runs. The block avoids the
  host defaults and the cluster harness's fixed ports.

```sh
export CW_E2E_PEBBLE_PORT=46400
export CW_E2E_PEBBLE_MGMT_PORT=46401
export CW_E2E_CHALLTESTSRV_DNS_PORT=48453
export CW_E2E_CHALLTESTSRV_HTTP_PORT=48455
export CW_E2E_ETCD_PORT=42779
export CW_E2E_APISIX_ADMIN_PORT=49580
export CW_E2E_APISIX_SSL_PORT=49843
```

## Launch

Initialize the pinned acme.sh submodule, then build and start this run's
Pebble, challtestsrv, etcd, and APISIX services:

```sh
git submodule update --init --recursive
sh tests/e2e/run.sh up
```

Success means `up` exits 0 and the current evidence directory contains
`up/result.json` with `rc: 0` and `up.log`. The run's project and ports are
recorded in `state/env`.

## Doctor

Run the read-only build, ownership, port, authentication, and readiness checks:

```sh
sh tests/e2e/run.sh doctor
```

Success means exit 0, `doctor/doctor.rc` contains `0`, and
`doctor/doctor.txt` ends with `doctor ok`. Doctor performs no build, start,
stop, restart, exec, or write operation.

## Drive

For the complete registered single-Node journey, run:

```sh
sh tests/e2e/run.sh drive all
```

To reproduce one feature, use its exact registered name:

```sh
sh tests/e2e/run.sh drive issuance
sh tests/e2e/run.sh drive renewal
sh tests/e2e/run.sh drive keep
sh tests/e2e/run.sh drive restart-process
sh tests/e2e/run.sh drive recreate-preserve
sh tests/e2e/run.sh drive reinit-volumes
sh tests/e2e/run.sh drive recovery
```

`drive` never tears the environment down. The `issuance` aliases are
`first-issuance` and `initial-issuance`; the `recovery` alias is
`deploy-recovery`. The remaining accepted aliases are `keep-noop`,
`process-restart`, `recreate`, `volume-preserve`, `reinit`, and
`volume-reinit`. Run `recovery` last in a shared run because its harness-owned
failure injection stops Pebble and challtestsrv. Use the per-feature documents
under `docs/verification/` for prerequisites and observable end states.

Each invocation writes a result file under `features/`; the persistence
features also write a `*-result.json` file under `persistence/`.

## Evidence

Refresh evidence after a drive and before cleanup:

```sh
sh tests/e2e/run.sh collect
```

Resolve the current run directory and inspect the manifest, feature results,
and private-key scan with these exact helpers:

```sh
cat .e2e-evidence/current
find "$(cat .e2e-evidence/current)" -maxdepth 2 -type f | sort
jq . "$(cat .e2e-evidence/current)/manifest.json"
jq -s . "$(cat .e2e-evidence/current)"/features/*.json
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
cat "$(cat .e2e-evidence/current)/state/env"
```

The required success evidence is:

- `manifest.json` has `result: "success"` and `exit_code: 0`.
- Every requested `features/*.json` has `result: "success"` and `rc: 0`.
- `security/private-key-scan.txt` contains `private key scan: clean`.
- `certificates/`, `issued/`, `locks/`, `apisix/`, `etcd/`, `cycles/`, and
  `persistence/` contain the feature-specific observations described in the
  feature map.

## Cleanup

Remove only the current run's Compose resources while retaining its evidence:

```sh
sh tests/e2e/run.sh down
cat "$(cat .e2e-evidence/current)/down/result.json"
cat "$(cat .e2e-evidence/current)/security/private-key-scan.txt"
```

`down/result.json` must have `rc: 0`. The evidence directory and manifest must
still exist after `down`; a second `down` is a no-op. Do not run `make clean`
as a substitute: it removes `.cache`, not evidence, and does not stop the run.

## Helper commands

Show the staged CLI contract, inspect the run identity, and perform an
independent private-key check after cleanup:

```sh
sh tests/e2e/run.sh help
cat .e2e-evidence/current
cat "$(cat .e2e-evidence/current)/state/env"
if grep -R -l -E -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' "$(cat .e2e-evidence/current)"; then
  printf 'private key material found\n' >&2
else
  printf 'private-key scan: clean\n'
fi
```

Treat any grep match as a failure. The final line must be
`private-key scan: clean`; the evidence remains after `down`.

For the default one-shot CI-equivalent single-Node run, use `make test-e2e`
with the same exports. Use `make lint` for the repository shell/Docker lint
gate. Cluster and real-host verification are separate gates.