## Agent skills

### Issue tracker

Issues and specs live as GitHub issues in `ppzxc/certwarden`. See `docs/agents/issue-tracker.md`.

### Triage labels

Five canonical roles, label strings equal to role names (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one root `GLOSSARY.md` and `docs/adr/`. See `docs/agents/domain.md`.

### Verification

For single-Node verification, use the one canonical skill at
`.agents/skills/certwarden-verification/SKILL.md` and the feature map in
`docs/verification/README.md`. The default checks are `make lint`, `make test`,
and `make test-e2e` (the one-shot `sh tests/e2e/run.sh all`). For staged live
runs, export the skill's isolated port block, then use
`sh tests/e2e/run.sh up`, `doctor`, `drive`, `collect`, and `down`; `down`
preserves `.e2e-evidence/`. The single-host cluster simulation is the separate
`make test-e2e-cluster`; neither single-Node nor that simulation proves real
three-host, Cloudflare, or Let's Encrypt staging coverage.
