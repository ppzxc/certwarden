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
  test-e2e-full ci clean; do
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
if [ -n "${MAKEFILE_TEST_DETAIL_LOG:-}" ]; then
  {
    printf '%s' "${0##*/}"
    if [ "$#" -gt 0 ]; then
      printf ' %s' "$*"
    fi
    printf '\n'
    for _cw_detail_var in \
      CW_E2E_NIGHTLY_INCLUDE_MANUAL \
      CW_E2E_PEBBLE_PORT CW_E2E_PEBBLE_MGMT_PORT \
      CW_E2E_CHALLTESTSRV_DNS_PORT CW_E2E_CHALLTESTSRV_HTTP_PORT \
      CW_E2E_ETCD_PORT \
      CW_E2E_APISIX_ADMIN_PORT CW_E2E_APISIX_SSL_PORT \
      CW_E2E_ETCD1_PORT CW_E2E_ETCD2_PORT CW_E2E_ETCD3_PORT \
      CW_E2E_APISIX1_ADMIN_PORT CW_E2E_APISIX2_ADMIN_PORT \
      CW_E2E_APISIX3_ADMIN_PORT \
      CW_E2E_APISIX1_SSL_PORT CW_E2E_APISIX2_SSL_PORT \
      CW_E2E_APISIX3_SSL_PORT
    do
      eval "_cw_detail_value=\${$_cw_detail_var-unset}"
      printf '%s=%s\n' "$_cw_detail_var" "$_cw_detail_value"
    done
  } >> "$MAKEFILE_TEST_DETAIL_LOG"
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

cw_detail_block() {
  awk -v cmd="$1" '
    $0 !~ /^CW_E2E_/ { inblock = ($0 == cmd) }
    inblock { print }
  ' "$MAKEFILE_TEST_DETAIL_LOG"
}

full_coverage_cmd='coverage.sh --bats-result .e2e-evidence/bats-result.json --require-executed bats,single-node,cluster-pr,cluster-nightly,cluster-manual'
cat > "$tmp/single-detail.expected" << 'EOF'
run.sh all
CW_E2E_NIGHTLY_INCLUDE_MANUAL=unset
CW_E2E_PEBBLE_PORT=46400
CW_E2E_PEBBLE_MGMT_PORT=46401
CW_E2E_CHALLTESTSRV_DNS_PORT=48453
CW_E2E_CHALLTESTSRV_HTTP_PORT=48455
CW_E2E_ETCD_PORT=42779
CW_E2E_APISIX_ADMIN_PORT=49580
CW_E2E_APISIX_SSL_PORT=49843
CW_E2E_ETCD1_PORT=unset
CW_E2E_ETCD2_PORT=unset
CW_E2E_ETCD3_PORT=unset
CW_E2E_APISIX1_ADMIN_PORT=unset
CW_E2E_APISIX2_ADMIN_PORT=unset
CW_E2E_APISIX3_ADMIN_PORT=unset
CW_E2E_APISIX1_SSL_PORT=unset
CW_E2E_APISIX2_SSL_PORT=unset
CW_E2E_APISIX3_SSL_PORT=unset
EOF
cat > "$tmp/cluster-detail.expected" << 'EOF'
run.sh nightly
CW_E2E_NIGHTLY_INCLUDE_MANUAL=1
CW_E2E_PEBBLE_PORT=35000
CW_E2E_PEBBLE_MGMT_PORT=36000
CW_E2E_CHALLTESTSRV_DNS_PORT=39053
CW_E2E_CHALLTESTSRV_HTTP_PORT=39055
CW_E2E_ETCD_PORT=unset
CW_E2E_APISIX_ADMIN_PORT=unset
CW_E2E_APISIX_SSL_PORT=unset
CW_E2E_ETCD1_PORT=33379
CW_E2E_ETCD2_PORT=33380
CW_E2E_ETCD3_PORT=33381
CW_E2E_APISIX1_ADMIN_PORT=40180
CW_E2E_APISIX2_ADMIN_PORT=40181
CW_E2E_APISIX3_ADMIN_PORT=40182
CW_E2E_APISIX1_SSL_PORT=40343
CW_E2E_APISIX2_SSL_PORT=40344
CW_E2E_APISIX3_SSL_PORT=40345
EOF

export MAKEFILE_TEST_DETAIL_LOG="$tmp/full.detail"
: > "$MAKEFILE_TEST_LOG"
: > "$MAKEFILE_TEST_DETAIL_LOG"
printf '%s\n' 'lint.sh' "$test_sequence" 'run.sh all' 'run.sh nightly' \
  "$full_coverage_cmd" > "$tmp/full.expected"
make -C "$tmp" test-e2e-full > "$tmp/full.out" 2>&1 ||
  fail "make test-e2e-full failed"
diff -u "$tmp/full.expected" "$MAKEFILE_TEST_LOG" > "$tmp/full.diff" ||
  fail "make test-e2e-full ran an unexpected command sequence"
[ "$(cat "$tmp/.e2e-evidence/bats-result.json")" = \
  '{"result":"success","tier":"bats"}' ] ||
  fail "make test-e2e-full did not record Bats success"
cw_detail_block 'run.sh all' > "$tmp/single-detail.actual"
diff -u "$tmp/single-detail.expected" "$tmp/single-detail.actual" \
  > "$tmp/single-detail.diff" ||
  fail "make test-e2e-full did not use the single-Node port block"
cw_detail_block 'run.sh nightly' > "$tmp/cluster-detail.actual"
diff -u "$tmp/cluster-detail.expected" "$tmp/cluster-detail.actual" \
  > "$tmp/cluster-detail.diff" ||
  fail "make test-e2e-full did not use the cluster port block or manual inclusion"

: > "$MAKEFILE_TEST_LOG"
printf '%s\n' 'lint.sh' "$test_sequence" 'run.sh all' 'run.sh nightly' \
  "$full_coverage_cmd" > "$tmp/full-lint-failure.expected"
if MAKEFILE_TEST_FAIL=lint.sh make -C "$tmp" test-e2e-full \
  > "$tmp/full-lint-failure.out" 2>&1; then
  fail "make test-e2e-full succeeded after a lint failure"
fi
diff -u "$tmp/full-lint-failure.expected" "$MAKEFILE_TEST_LOG" \
  > "$tmp/full-lint-failure.diff" ||
  fail "make test-e2e-full did not continue after a lint failure"
[ "$(cat "$tmp/.e2e-evidence/bats-result.json")" = \
  '{"result":"success","tier":"bats"}' ] ||
  fail "make test-e2e-full recorded Bats failure after a lint failure"

: > "$MAKEFILE_TEST_LOG"
cat > "$tmp/full-test-failure.expected" << 'EOF'
lint.sh
skeleton.sh
run.sh all
run.sh nightly
EOF
printf '%s\n' "$full_coverage_cmd" >> "$tmp/full-test-failure.expected"
if MAKEFILE_TEST_FAIL=skeleton.sh make -C "$tmp" test-e2e-full \
  > "$tmp/full-test-failure.out" 2>&1; then
  fail "make test-e2e-full succeeded after a test failure"
fi
diff -u "$tmp/full-test-failure.expected" "$MAKEFILE_TEST_LOG" \
  > "$tmp/full-test-failure.diff" ||
  fail "make test-e2e-full did not continue after a test failure"
[ "$(cat "$tmp/.e2e-evidence/bats-result.json")" = \
  '{"result":"failure","tier":"bats"}' ] ||
  fail "make test-e2e-full did not record Bats failure after a test failure"
unset MAKEFILE_TEST_DETAIL_LOG
rm -rf "$tmp/.e2e-evidence"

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
