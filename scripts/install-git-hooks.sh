#!/bin/sh
# Point this clone's pre-commit hook at .githooks/pre-commit.
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
hooks=$(git -C "$root" rev-parse --git-path hooks)
mkdir -p "$hooks"
cp "$root/.githooks/pre-commit" "$hooks/pre-commit"
chmod 755 "$hooks/pre-commit"
printf 'installed %s/pre-commit\n' "$hooks"
