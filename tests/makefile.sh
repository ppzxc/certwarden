#!/bin/sh
set -eu

# Keep the outer make's flags and jobserver out of the fixture makes.
unset MAKEFLAGS MFLAGS MAKELEVEL

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

fail() {
  printf 'makefile: %s\n' "$*" >&2
  exit 1
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM

cp Makefile "$tmp/Makefile" 2> /dev/null || fail "Makefile is missing"

make -C "$tmp" help > "$tmp/help.out" 2>&1 || fail "make help failed"
for target in help lint test test-image test-e2e test-e2e-cluster \
  test-e2e-cluster-restart test-e2e-cluster-nightly test-e2e-coverage \
  ci clean; do
  grep -q "make $target" "$tmp/help.out" ||
    fail "make help does not document make $target"
done

make -C "$tmp" > "$tmp/default.out" 2>&1 || fail "make without a target failed"
grep -q 'make test-e2e' "$tmp/default.out" ||
  fail "make without a target does not show help"

export MAKEFILE_TEST_LOG="$tmp/calls.log"

cw_make_stub() {
  _cw_make_stub_path=$1
  mkdir -p "$tmp/$(dirname "$_cw_make_stub_path")"
  cat > "$tmp/$_cw_make_stub_path" << 'EOF'
#!/bin/sh
printf '%s' "${0##*/}" >> "$MAKEFILE_TEST_LOG"
if [ "$#" -gt 0 ]; then
  printf ' %s' "$*" >> "$MAKEFILE_TEST_LOG"
fi
printf '\n' >> "$MAKEFILE_TEST_LOG"
if [ "${MAKEFILE_TEST_SLOW:-}" = "${0##*/}" ]; then
  sleep 1
fi
if [ "${MAKEFILE_TEST_FAIL:-}" = "${0##*/}" ]; then
  exit 1
fi
if [ -n "${MAKEFILE_TEST_ENV_LOG:-}" ]; then
  printf '%s\n' "${CW_E2E_NIGHTLY_INCLUDE_MANUAL-unset}" \
    > "$MAKEFILE_TEST_ENV_LOG"
fi
EOF
  chmod +x "$tmp/$_cw_make_stub_path"
}

for script in \
  scripts/lint.sh \
  tests/skeleton.sh \
  tests/node_template.sh \
  tests/cluster_topology.sh \
  tests/cluster_scenarios.sh \
  tests/etcd_checksum_gate.sh \
  tests/makefile.sh \
  tests/image_pin.sh \
  tests/e2e/run.sh \
  tests/e2e/cluster/run.sh \
  tests/e2e/coverage.sh \
  .cache/bats-core/bin/bats
do
  cw_make_stub "$script"
done

export MAKEFILE_TEST_STUB="$tmp/tests/skeleton.sh"
mkdir -p "$tmp/bin"
cat > "$tmp/bin/git" << 'EOF'
#!/bin/sh
printf 'git %s\n' "$*" >> "$MAKEFILE_TEST_LOG"
for _cw_git_dest; do :
done
if [ -e "$_cw_git_dest" ] && [ -n "$(ls -A "$_cw_git_dest")" ]; then
  printf 'fatal: destination path exists and is not empty\n' >&2
  exit 128
fi
mkdir -p "$_cw_git_dest/bin"
cp "$MAKEFILE_TEST_STUB" "$_cw_git_dest/bin/bats"
chmod +x "$_cw_git_dest/bin/bats"
EOF
chmod +x "$tmp/bin/git"

test_sequence='skeleton.sh
node_template.sh
cluster_topology.sh
cluster_scenarios.sh
etcd_checksum_gate.sh
makefile.sh
bats tests/*.bats'

: > "$MAKEFILE_TEST_LOG"
printf '%s\n' "$test_sequence" > "$tmp/test.expected"
make -C "$tmp" test > "$tmp/test.out" 2>&1 || fail "make test failed"
diff -u "$tmp/test.expected" "$MAKEFILE_TEST_LOG" > "$tmp/test.diff" ||
  fail "make test ran an unexpected command sequence"

: > "$MAKEFILE_TEST_LOG"
printf '%s\n' 'lint.sh' "$test_sequence" 'image_pin.sh' 'run.sh' \
  'run.sh' > "$tmp/ci.expected"
make -C "$tmp" ci > "$tmp/ci.out" 2>&1 || fail "make ci failed"
diff -u "$tmp/ci.expected" "$MAKEFILE_TEST_LOG" > "$tmp/ci.diff" ||
  fail "make ci ran an unexpected command sequence"

: > "$MAKEFILE_TEST_LOG"
printf 'run.sh restart-matrix\n' > "$tmp/restart.expected"
make -C "$tmp" test-e2e-cluster-restart > "$tmp/restart.out" 2>&1 ||
  fail "make test-e2e-cluster-restart failed"
diff -u "$tmp/restart.expected" "$MAKEFILE_TEST_LOG" > "$tmp/restart.diff" ||
  fail "make test-e2e-cluster-restart ran an unexpected command"

export MAKEFILE_TEST_ENV_LOG="$tmp/nightly.env"
: > "$MAKEFILE_TEST_LOG"
printf 'run.sh nightly\n' > "$tmp/nightly.expected"
make -C "$tmp" test-e2e-cluster-nightly > "$tmp/nightly.out" 2>&1 ||
  fail "make test-e2e-cluster-nightly failed"
diff -u "$tmp/nightly.expected" "$MAKEFILE_TEST_LOG" > "$tmp/nightly.diff" ||
  fail "make test-e2e-cluster-nightly ran an unexpected command"
[ "$(cat "$MAKEFILE_TEST_ENV_LOG")" = 1 ] ||
  fail "make test-e2e-cluster-nightly did not include manual scenarios by default"

: > "$MAKEFILE_TEST_LOG"
CW_E2E_NIGHTLY_INCLUDE_MANUAL=0 make -C "$tmp" test-e2e-cluster-nightly \
  > "$tmp/nightly-scheduled.out" 2>&1 ||
  fail "scheduled-mode test-e2e-cluster-nightly failed"
[ "$(cat "$MAKEFILE_TEST_ENV_LOG")" = 0 ] ||
  fail "make test-e2e-cluster-nightly overrode CW_E2E_NIGHTLY_INCLUDE_MANUAL=0"
unset MAKEFILE_TEST_ENV_LOG

: > "$MAKEFILE_TEST_LOG"
printf 'coverage.sh\n' > "$tmp/coverage.expected"
make -C "$tmp" test-e2e-coverage > "$tmp/coverage.out" 2>&1 ||
  fail "make test-e2e-coverage failed"
diff -u "$tmp/coverage.expected" "$MAKEFILE_TEST_LOG" > "$tmp/coverage.diff" ||
  fail "make test-e2e-coverage ran an unexpected command"

: > "$MAKEFILE_TEST_LOG"
printf 'lint.sh\n' > "$tmp/ci-failure.expected"
if MAKEFILE_TEST_FAIL=lint.sh MAKEFILE_TEST_SLOW=lint.sh \
  make -C "$tmp" -j ci > "$tmp/ci-failure.out" 2>&1; then
  fail "make -j ci succeeded after a lint failure"
fi
diff -u "$tmp/ci-failure.expected" "$MAKEFILE_TEST_LOG" \
  > "$tmp/ci-failure.diff" ||
  fail "make -j ci did not stop at the failing target"

: > "$MAKEFILE_TEST_LOG"
cat > "$tmp/failure.expected" << 'EOF'
skeleton.sh
node_template.sh
EOF
if MAKEFILE_TEST_FAIL=node_template.sh make -C "$tmp" test \
  > "$tmp/failure.out" 2>&1; then
  fail "make test succeeded after a test failure"
fi
diff -u "$tmp/failure.expected" "$MAKEFILE_TEST_LOG" > "$tmp/failure.diff" ||
  fail "make test did not stop at the failing test"

printf '%s\n' \
  'git clone --depth 1 --branch v1.11.0 https://github.com/bats-core/bats-core.git .cache/bats-core.tmp' \
  "$test_sequence" > "$tmp/bootstrap.expected"
rm -rf "$tmp/.cache/bats-core" "$tmp/.cache/bats-core.tmp"
: > "$MAKEFILE_TEST_LOG"
PATH="$tmp/bin:$PATH" make -C "$tmp" test > "$tmp/bootstrap.out" 2>&1 ||
  fail "make test did not bootstrap Bats"
diff -u "$tmp/bootstrap.expected" "$MAKEFILE_TEST_LOG" \
  > "$tmp/bootstrap.diff" ||
  fail "make test did not use the pinned Bats version"

mkdir -p "$tmp/.cache/lint-tools"
make -C "$tmp" clean > "$tmp/clean.out" 2>&1 || fail "make clean failed"
[ ! -e "$tmp/.cache" ] || fail "make clean did not remove .cache"

printf '%s\n' 'makefile help ok'
