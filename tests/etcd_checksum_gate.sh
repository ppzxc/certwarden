#!/bin/sh
# The etcd archive is installed only after SHA256SUMS matches that exact filename.
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

verify=$root/scripts/verify-etcd-archive.sh
[ -f "$verify" ] || fail "missing $verify"
grep -q 'scripts/verify-etcd-archive.sh' docker/apisix/Dockerfile ||
  fail "APISIX Dockerfile does not verify the etcd archive"
grep -q 'set -o pipefail' "$verify" || fail "checksum verification does not enable pipefail"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

name=etcd-v3.7.4-linux-test.tar.gz
archive=$tmp/$name
printf 'archive\n' > "$archive"
hash=$(sha256sum "$archive" | awk '{ print $1 }')
printf '%s  %s\n' "$hash" "$name" > "$tmp/SHA256SUMS"

sh "$verify" "$tmp/SHA256SUMS" "$archive" > /dev/null

unlisted=$tmp/not-listed.tar.gz
printf 'other\n' > "$unlisted"
if sh "$verify" "$tmp/SHA256SUMS" "$unlisted" > /dev/null 2>&1; then
  fail "an archive with no checksum line was accepted"
fi

: > "$tmp/EMPTY"
if sh "$verify" "$tmp/EMPTY" "$archive" > /dev/null 2>&1; then
  fail "an empty SHA256SUMS file was accepted"
fi

printf '%s  %s\n' "$(printf '%064d' 0)" "$name" > "$tmp/BAD"
if sh "$verify" "$tmp/BAD" "$archive" > /dev/null 2>&1; then
  fail "a mismatched checksum was accepted"
fi

# A dot in the filename must not match a different sums entry.
lookalike=etcd-v3X7X4-linux-test.tar.gz
printf '%s  %s\n' "$hash" "$lookalike" > "$tmp/LOOKALIKE"
if sh "$verify" "$tmp/LOOKALIKE" "$archive" > /dev/null 2>&1; then
  fail "a different filename matched the archive"
fi

printf '%s\n' "etcd checksum gate ok"
