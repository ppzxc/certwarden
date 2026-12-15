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
if [ "$output" = / ] || [ "$output" = . ] || [ "$output" = .. ]; then
  fail "unsafe output directory: $output"
fi

_run_real=$(realpath -m -- "$run_dir") ||
  fail "could not resolve run directory: $run_dir"
_output_real=$(realpath -m -- "$output") ||
  fail "could not resolve output directory: $output"
if [ "$_output_real" = "$_run_real" ] ||
  [ "${_run_real#"$_output_real/"}" != "$_run_real" ] ||
  [ "${_output_real#"$_run_real/"}" != "$_output_real" ]; then
  fail "output directory overlaps input run directory: $output"
fi
_out_parent=$(dirname "$_output_real")
_out_base=$(basename "$_output_real")
if [ -z "$_out_base" ] || [ "$_out_base" = . ] || [ "$_out_base" = .. ] ||
  [ "$_out_base" = / ]; then
  fail "invalid output directory name: $output"
fi

[ -f "$_run_real/manifest.json" ] || fail "run manifest is missing"
[ -f "$_run_real/security/private-key-scan.rc" ] ||
  fail "final private-key scan record is missing"
[ -f "$_run_real/security/private-key-scan.txt" ] ||
  fail "final private-key scan result is missing"
_scan_rc=$(cat "$_run_real/security/private-key-scan.rc" 2> /dev/null) ||
  fail "could not read private-key scan rc"
case $_scan_rc in
  '' | *[!0-9]*) fail "invalid private-key scan rc: $_scan_rc" ;;
esac
[ "$_scan_rc" -eq 0 ] || fail "private-key scan failed; refusing to publish evidence"
_scan_status=$(head -n 1 "$_run_real/security/private-key-scan.txt" 2> /dev/null) ||
  fail "could not read private-key scan result"
[ "$_scan_status" = "private key scan: clean" ] ||
  fail "private-key scan is not clean: $_scan_status"
_manifest_security_rc=$(jq -r '.security.private_key_scan_rc // "missing"' \
  "$_run_real/manifest.json" 2> /dev/null) ||
  fail "invalid manifest JSON"
_manifest_security_status=$(jq -r \
  '.security.private_key_scan // "missing"' "$_run_real/manifest.json" \
  2> /dev/null) || fail "invalid manifest JSON"
[ "$_manifest_security_rc" = 0 ] ||
  fail "manifest does not record a clean private-key scan"
[ "$_manifest_security_status" = "private key scan: clean" ] ||
  fail "manifest private-key scan status is not clean"

_base=$(basename "$_run_real")
if [ -z "$_base" ] || [ "$_base" = . ] || [ "$_base" = .. ] ||
  [ "$_base" = / ]; then
  fail "invalid run directory name"
fi

_staged=
_file_list=
_stage_list=
_backup=
cleanup() {
  [ -z "${_staged:-}" ] || rm -rf "$_staged"
  [ -z "${_file_list:-}" ] || rm -f "$_file_list"
  [ -z "${_stage_list:-}" ] || rm -f "$_stage_list"
}
trap cleanup EXIT INT TERM

mkdir -p "$_out_parent" || fail "could not create output parent directory"
_staged=$(mktemp -d "$_out_parent/.publish.XXXXXX") ||
  fail "could not create staging directory"
_file_list=$(mktemp "$_out_parent/.publish-list.XXXXXX") ||
  fail "could not create file list"
if ! (
  cd "$_run_real"
  find . -type f -print
) > "$_file_list"; then
  fail "could not enumerate input run directory"
fi
[ -s "$_file_list" ] || fail "input run directory contains no files"

mkdir -p "$_staged/$_base"
while IFS= read -r _relative; do
  _relative=${_relative#./}
  _target=$_staged/$_base/$_relative
  mkdir -p "$(dirname "$_target")" ||
    fail "could not create staged directory for $_relative"
  cp "$_run_real/$_relative" "$_target" ||
    fail "could not copy staged evidence file $_relative"
done < "$_file_list"

[ -f "$_staged/$_base/manifest.json" ] ||
  fail "staged copy is missing manifest.json"
[ -f "$_staged/$_base/security/private-key-scan.rc" ] ||
  fail "staged copy is missing security/private-key-scan.rc"
[ -f "$_staged/$_base/security/private-key-scan.txt" ] ||
  fail "staged copy is missing security/private-key-scan.txt"

_stage_list=$(mktemp "$_out_parent/.publish-stage-list.XXXXXX") ||
  fail "could not create staged file list"
if ! (
  cd "$_staged"
  find . -type f -print
) > "$_stage_list"; then
  fail "could not enumerate staged evidence"
fi
while IFS= read -r _relative; do
  _staged_file=$_staged/${_relative#./}
  _grep_rc=0
  grep -Eq -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' "$_staged_file" ||
    _grep_rc=$?
  case $_grep_rc in
    0)
      fail "private key material found in staged evidence; refusing to publish"
      ;;
    1) ;;
    *)
      fail "could not scan staged evidence file: $_staged_file"
      ;;
  esac
done < "$_stage_list"

if [ -n "$pointer" ]; then
  printf '%s\n' "$_base" > "$_staged/$pointer" ||
    fail "could not write pointer file"
fi

if [ -e "$_output_real" ] || [ -L "$_output_real" ]; then
  _backup="${_output_real}.old.$$"
  rm -rf -- "$_backup"
  mv -- "$_output_real" "$_backup" ||
    fail "could not preserve existing output directory"
fi
if ! mv -- "$_staged" "$_output_real"; then
  if [ -n "$_backup" ] && [ -e "$_backup" ]; then
    mv -- "$_backup" "$_output_real" 2> /dev/null || true
  fi
  fail "could not install published evidence directory"
fi
_staged=
if [ -n "$_backup" ]; then
  rm -rf -- "$_backup"
fi
trap - EXIT INT TERM
cleanup
printf 'published evidence: %s\n' "$output"
