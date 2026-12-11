#!/bin/sh
# Verify one etcd release archive against an upstream SHA256SUMS file.
# A missing filename or a hash mismatch exits non-zero before install.
set -eu
# pipefail is not POSIX. Alpine ash turns it on. dash rejects it, and the
# checksum pipeline still fails there because sha256sum is the last command.
if (set -o pipefail) 2> /dev/null; then
  set -o pipefail
fi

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
