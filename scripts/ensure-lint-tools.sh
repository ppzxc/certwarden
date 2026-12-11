#!/bin/sh
# Install the pinned ShellCheck, shfmt, hadolint, and checkbashisms binaries.
# Prints the directory that contains them. Progress goes to stderr.
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cache=$root/.cache/lint-tools
bindir=$cache/bin
sums=$root/third_party/lint/SHA256SUMS
stamp=$cache/versions
expected='shellcheck v0.12.0
shfmt v3.15.0
hadolint v2.16.1
checkbashisms v2.26.18'

if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$expected" ] &&
  [ -x "$bindir/shellcheck" ] && [ -x "$bindir/shfmt" ] &&
  [ -x "$bindir/hadolint" ] && [ -x "$bindir/checkbashisms" ]; then
  printf '%s\n' "$bindir"
  exit 0
fi

verify_file() {
  file=$1
  name=${file##*/}
  line=$(awk -v name="$name" '
    $2 == name { count++; line = $0 }
    END {
      if (count != 1) exit 1
      print line
    }
  ' "$sums") || return 1
  dir=${file%/*}
  (
    cd "$dir"
    printf '%s\n' "$line" | sha256sum -c - >&2
  )
}

case $(uname -m) in
  aarch64 | arm64)
    shellcheck_arch=linux.aarch64
    shfmt_arch=linux_arm64
    hadolint_arch=linux-arm64
    ;;
  x86_64 | amd64)
    shellcheck_arch=linux.x86_64
    shfmt_arch=linux_amd64
    hadolint_arch=linux-x86_64
    ;;
  *)
    printf 'unsupported architecture: %s\n' "$(uname -m)" >&2
    exit 1
    ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$bindir"

fetch() {
  name=$1
  url=$2
  printf 'fetch %s\n' "$name" >&2
  curl -fsSL -o "$tmp/$name" "$url"
  verify_file "$tmp/$name"
}

shellcheck_name=shellcheck-v0.12.0.${shellcheck_arch}.tar.xz
fetch "$shellcheck_name" \
  "https://github.com/koalaman/shellcheck/releases/download/v0.12.0/${shellcheck_name}"
tar -xJf "$tmp/$shellcheck_name" -C "$tmp"
cp "$tmp/shellcheck-v0.12.0/shellcheck" "$bindir/shellcheck"

shfmt_name=shfmt_v3.15.0_${shfmt_arch}
fetch "$shfmt_name" \
  "https://github.com/mvdan/sh/releases/download/v3.15.0/${shfmt_name}"
cp "$tmp/$shfmt_name" "$bindir/shfmt"

hadolint_name=hadolint-${hadolint_arch}
fetch "$hadolint_name" \
  "https://github.com/hadolint/hadolint/releases/download/v2.16.1/${hadolint_name}"
cp "$tmp/$hadolint_name" "$bindir/hadolint"

fetch checkbashisms.pl \
  "https://salsa.debian.org/debian/devscripts/-/raw/v2.26.18/scripts/checkbashisms.pl"
cp "$tmp/checkbashisms.pl" "$bindir/checkbashisms"

chmod 755 "$bindir/shellcheck" "$bindir/shfmt" "$bindir/hadolint" "$bindir/checkbashisms"
printf '%s\n' "$expected" > "$stamp"
printf '%s\n' "$bindir"
