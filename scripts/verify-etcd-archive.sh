#!/bin/sh
# Verify one etcd release archive against an upstream SHA256SUMS file.
# A missing filename or a hash mismatch exits non-zero before install.
set -eu
set -o pipefail

sums=${1:?SHA256SUMS path required}
archive=${2:?archive path required}

[ -f "$sums" ] || exit 1
[ -f "$archive" ] || exit 1

name=${archive##*/}
dir=${archive%/*}
[ "$dir" != "$archive" ] || dir=.

line=$(awk -v name="$name" '
  $2 == name { count++; line = $0 }
  END {
    if (count != 1) exit 1
    print line
  }
' "$sums") || exit 1

[ -n "$line" ] || exit 1

(
  cd "$dir"
  printf '%s\n' "$line" | sha256sum -c -
)
