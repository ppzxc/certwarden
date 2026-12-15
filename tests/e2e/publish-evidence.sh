#!/bin/sh
# Publish one sanitized E2E run directory. The uploader must consume this
# selected copy, never the producer's whole evidence root.
set -eu

fail() {
  printf 'publish-evidence: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat << 'EOF'
Usage: tests/e2e/publish-evidence.sh [--pointer NAME] --output DIR RUN_DIR

Copies only RUN_DIR into a clean output tree, verifies its final private-key
scan status, scans every staged file again, and only then makes DIR available.
EOF
}

pointer=
output=
run_dir=
while [ "$#" -gt 0 ]; do
  case $1 in
    --pointer)
      [ "$#" -ge 2 ] || fail "--pointer requires a value"
      pointer=$2
      shift 2
      ;;
    --output)
      [ "$#" -ge 2 ] || fail "--output requires a value"
      output=$2
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    --*)
      usage >&2
      fail "unknown option $1"
      ;;
    *)
      [ -z "$run_dir" ] || fail "only one run directory may be published"
      run_dir=$1
      shift
      ;;
  esac
done

[ -n "$run_dir" ] || fail "missing run directory"
[ -d "$run_dir" ] || fail "run directory does not exist: $run_dir"
[ -n "$output" ] || fail "missing --output directory"
case $pointer in
  '' | *[!a-z0-9-]*) [ -z "$pointer" ] || fail "invalid pointer name: $pointer" ;;
esac
if [ -z "$output" ] || [ "$output" = / ] || [ "$output" = . ] ||
  [ "$output" = .. ]; then
  fail "unsafe output directory: $output"
fi

[ -f "$run_dir/manifest.json" ] || fail "run manifest is missing"
[ -f "$run_dir/security/private-key-scan.rc" ] ||
  fail "final private-key scan record is missing"
[ -f "$run_dir/security/private-key-scan.txt" ] ||
  fail "final private-key scan result is missing"
_scan_rc=$(cat "$run_dir/security/private-key-scan.rc" 2> /dev/null) ||
  fail "could not read private-key scan rc"
case $_scan_rc in
  '' | *[!0-9]*) fail "invalid private-key scan rc: $_scan_rc" ;;
esac
[ "$_scan_rc" -eq 0 ] || fail "private-key scan failed; refusing to publish evidence"
_scan_status=$(head -n 1 "$run_dir/security/private-key-scan.txt" 2> /dev/null) ||
  fail "could not read private-key scan result"
[ "$_scan_status" = "private key scan: clean" ] ||
  fail "private-key scan is not clean: $_scan_status"
_manifest_security_rc=$(jq -r '.security.private_key_scan_rc // "missing"' \
  "$run_dir/manifest.json" 2> /dev/null) ||
  fail "invalid manifest JSON"
_manifest_security_status=$(jq -r \
  '.security.private_key_scan // "missing"' "$run_dir/manifest.json" \
  2> /dev/null) || fail "invalid manifest JSON"
[ "$_manifest_security_rc" = 0 ] ||
  fail "manifest does not record a clean private-key scan"
[ "$_manifest_security_status" = "private key scan: clean" ] ||
  fail "manifest private-key scan status is not clean"

mkdir -p "$(dirname "$output")"
rm -rf -- "$output"
_staged=$(mktemp -d "$(dirname "$output")/.publish.XXXXXX") ||
  fail "could not create staging directory"
cleanup() {
  rm -rf "$_staged"
}
trap cleanup EXIT INT TERM

_base=$(basename "$run_dir")
if [ -z "$_base" ] || [ "$_base" = . ] || [ "$_base" = .. ] ||
  [ "$_base" = / ]; then
  fail "invalid run directory name"
fi
mkdir -p "$_staged/$_base"
(
  cd "$run_dir"
  find . -type f -print
) | while IFS= read -r _relative; do
  _relative=${_relative#./}
  _target=$_staged/$_base/$_relative
  mkdir -p "$(dirname "$_target")"
  cp "$run_dir/$_relative" "$_target"
done

_secret_files=$(find "$_staged" -type f \
  -exec grep -El -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' {} + \
  2> /dev/null || true)
if [ -n "$_secret_files" ]; then
  fail "private key material found in staged evidence; refusing to publish"
fi

if [ -n "$pointer" ]; then
  printf '%s\n' "$_base" > "$_staged/$pointer"
fi

mv "$_staged" "$output"
_staged=
trap - EXIT INT TERM
printf 'published evidence: %s\n' "$output"
