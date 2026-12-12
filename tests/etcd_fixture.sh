#!/bin/sh
# Download etcd v3.7.4, verify the pinned SHA256SUMS, and print the bin directory.
# A second call does not download when the binaries exist and the checksum passed.
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)

case "$(uname -m)" in
  x86_64) arch=amd64 ;;
  aarch64 | arm64) arch=arm64 ;;
  *)
    printf 'unsupported architecture: %s\n' "$(uname -m)" >&2
    exit 1
    ;;
esac

version=v3.7.4
name=etcd-${version}-linux-${arch}.tar.gz
cache=$root/.cache/etcd/${version}
dir=$cache/etcd-${version}-linux-${arch}
archive=$cache/$name
stamp=$cache/checksum-ok
sums=$root/third_party/etcd/${version}/SHA256SUMS
verify=$root/scripts/verify-etcd-archive.sh

if [ -x "$dir/etcd" ] && [ -x "$dir/etcdctl" ] && [ -f "$stamp" ]; then
  printf '%s\n' "$dir"
  exit 0
fi

mkdir -p "$cache"

if [ ! -f "$archive" ]; then
  tmp=$(mktemp "$cache/download.XXXXXX")
  url=https://github.com/etcd-io/etcd/releases/download/${version}/${name}
  if ! curl -fsSL -o "$tmp" "$url"; then
    rm -f "$tmp"
    exit 1
  fi
  mv "$tmp" "$archive"
fi

sh "$verify" "$sums" "$archive" > /dev/null
tar -xzf "$archive" -C "$cache"
chmod 755 "$dir/etcd" "$dir/etcdctl"
: > "$stamp"
printf '%s\n' "$dir"
