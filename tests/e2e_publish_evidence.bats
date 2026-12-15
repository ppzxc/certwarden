#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  CERTWARDEN_ROOT=$(CDPATH='' cd -- "$BATS_TEST_DIRNAME/.." && pwd)
  export CERTWARDEN_ROOT
  PUBLISH=$CERTWARDEN_ROOT/tests/e2e/publish-evidence.sh
  EVIDENCE_ROOT=$BATS_TEST_TMPDIR/evidence
  RUN=$EVIDENCE_ROOT/run-one
  OUTPUT=$BATS_TEST_TMPDIR/published
  mkdir -p "$RUN/security" "$RUN/logs" "$EVIDENCE_ROOT/state"
  printf '0\n' >"$RUN/security/private-key-scan.rc"
  printf 'private key scan: clean\n' \
    >"$RUN/security/private-key-scan.txt"
  jq -n '{run_id: "run-one", result: "success", exit_code: 0,
    security: {private_key_scan_rc: 0,
      private_key_scan: "private key scan: clean"}}' \
    >"$RUN/manifest.json"
  printf 'clean log\n' >"$RUN/logs/compose.log"
  printf 'sibling\n' >"$EVIDENCE_ROOT/run-two.txt"
}

@test "publish evidence selects one run and writes a relative pointer" {
  run sh "$PUBLISH" --pointer current --output "$OUTPUT" "$RUN"

  [ "$status" -eq 0 ]
  [ -f "$OUTPUT/run-one/manifest.json" ]
  [ -f "$OUTPUT/run-one/logs/compose.log" ]
  [ "$(cat "$OUTPUT/current")" = run-one ]
  [ ! -e "$OUTPUT/run-two.txt" ]
  [ ! -e "$OUTPUT/state" ]
}

@test "publish evidence refuses a failed or missing security record" {
  printf '1\n' >"$RUN/security/private-key-scan.rc"
  run sh "$PUBLISH" --output "$OUTPUT" "$RUN"
  [ "$status" -ne 0 ]
  [ ! -e "$OUTPUT" ]

  printf '0\n' >"$RUN/security/private-key-scan.rc"
  rm -f "$RUN/security/private-key-scan.txt"
  run sh "$PUBLISH" --output "$OUTPUT" "$RUN"
  [ "$status" -ne 0 ]
  [ ! -e "$OUTPUT" ]
}

@test "publish evidence scans hidden files before exposing the output tree" {
  printf '%s\n' \
    '-----BEGIN PRIVATE KEY-----' \
    'PUBLISH_SECRET_MATERIAL' \
    '-----END PRIVATE KEY-----' \
    >"$RUN/.hidden-leak"

  run sh "$PUBLISH" --output "$OUTPUT" "$RUN"

  [ "$status" -ne 0 ]
  [ ! -e "$OUTPUT" ]
  case $output in
  *PUBLISH_SECRET_MATERIAL*) return 1 ;;
  esac
}

@test "publish evidence rejects overlapping input and output paths" {
  mkdir -p "$RUN/nested"
  run sh "$PUBLISH" --output "$RUN" "$RUN"
  [ "$status" -ne 0 ]
  [ -f "$RUN/manifest.json" ]

  run sh "$PUBLISH" --output "$RUN/nested" "$RUN"
  [ "$status" -ne 0 ]
  [ -f "$RUN/manifest.json" ]
}

@test "publish evidence preserves existing output until staging succeeds" {
  mkdir -p "$OUTPUT/previous"
  printf 'old\n' >"$OUTPUT/previous/marker"
  printf '%s\n' \
    '-----BEGIN PRIVATE KEY-----' \
    'PUBLISH_SECRET_MATERIAL' \
    '-----END PRIVATE KEY-----' \
    >"$RUN/leak.pem"

  run sh "$PUBLISH" --output "$OUTPUT" "$RUN"

  [ "$status" -ne 0 ]
  [ "$(cat "$OUTPUT/previous/marker")" = old ]
}

@test "publish evidence replaces existing output after staged copy succeeds" {
  mkdir -p "$OUTPUT/old"
  printf 'old\n' >"$OUTPUT/old/marker"

  run sh "$PUBLISH" --output "$OUTPUT" "$RUN"

  [ "$status" -eq 0 ]
  [ -f "$OUTPUT/run-one/manifest.json" ]
  [ ! -e "$OUTPUT/old" ]
}

@test "publish evidence keeps sanitized failure evidence when security is clean" {
  jq -n '{run_id: "run-one", result: "failure", exit_code: 1,
    security: {private_key_scan_rc: 0,
      private_key_scan: "private key scan: clean"}}' \
    >"$RUN/manifest.json"
  printf 'e2e: assertion failed\n' >"$RUN/logs/compose.log"

  run sh "$PUBLISH" --pointer cluster-current --output "$OUTPUT" "$RUN"

  [ "$status" -eq 0 ]
  [ -f "$OUTPUT/run-one/manifest.json" ]
  [ "$(cat "$OUTPUT/cluster-current")" = run-one ]
}
