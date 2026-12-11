#!/bin/sh
# Run one lint tool, or all four when called with no argument.
# The three shell tools read first-party shell files.
# hadolint reads the Dockerfile. third_party is not linted.
set -eu

usage() {
  printf 'usage: lint.sh [shellcheck|shfmt|checkbashisms|hadolint]\n' >&2
  exit 2
}

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

tool=${1:-all}
case $tool in
  all | shellcheck | shfmt | checkbashisms | hadolint) ;;
  *) usage ;;
esac

if [ "$#" -gt 1 ]; then
  usage
fi

bindir=$("$root/scripts/ensure-lint-tools.sh")
export PATH="$bindir:$PATH"

shell_files() {
  git ls-files --cached --others --exclude-standard -- \
    bin/certwarden \
    lib \
    plugins \
    scripts \
    tests |
    while IFS= read -r file; do
      case $file in
        bin/certwarden | *.sh) printf '%s\n' "$file" ;;
      esac
    done
}

set --
while IFS= read -r file; do
  set -- "$@" "$file"
done << EOF
$(shell_files)
EOF

if [ "$#" -eq 0 ]; then
  printf 'no shell files to lint\n' >&2
  exit 1
fi

run_shellcheck() {
  shellcheck --shell=sh --external-sources --severity=style "$@"
}

run_shfmt() {
  shfmt -d -ln posix -i 2 -ci -sr "$@"
}

run_checkbashisms() {
  checkbashisms "$@"
}

run_hadolint() {
  hadolint Dockerfile
}

case $tool in
  all)
    run_shellcheck "$@"
    run_shfmt "$@"
    run_checkbashisms "$@"
    run_hadolint
    ;;
  shellcheck) run_shellcheck "$@" ;;
  shfmt) run_shfmt "$@" ;;
  checkbashisms) run_checkbashisms "$@" ;;
  hadolint) run_hadolint ;;
esac
