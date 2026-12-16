#!/usr/bin/env bats

@test "release workflow gates the tag and publishes a signed GHCR image" {
  workflow="$BATS_TEST_DIRNAME/../.github/workflows/release.yml"
  [ -f "$workflow" ]

  grep -Fq "tags:" "$workflow"
  grep -Fq -- "- '[0-9]+.[0-9]+.[0-9]+'" "$workflow"
  grep -Fq 'MAJOR.MINOR.PATCH without a v prefix' "$workflow"
  grep -Fq '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' "$workflow"
  grep -Fq 'REGISTRY: ghcr.io' "$workflow"
  grep -Fq 'IMAGE_NAME: ${{ github.repository }}' "$workflow"

  grep -Fq 'git merge-base --is-ancestor "$GITHUB_SHA" origin/main' "$workflow"
  grep -Fq 'run: make ci' "$workflow"
  grep -Fq 'needs: verify' "$workflow"
  grep -Fq 'packages: write' "$workflow"
  grep -Fq 'contents: write' "$workflow"
  grep -Fq 'attestations: write' "$workflow"
  grep -Fq 'id-token: write' "$workflow"
  grep -Fq 'submodules: true' "$workflow"
  grep -Fq 'fetch-depth: 0' "$workflow"

  for action in \
    actions/checkout \
    docker/setup-buildx-action \
    docker/login-action \
    docker/metadata-action \
    docker/build-push-action \
    actions/attest
  do
    grep -Eq "^[[:space:]]+uses: $action@[0-9a-f]{40}([[:space:]]|$)" "$workflow"
  done

  grep -Fq 'group: release' "$workflow"
  grep -Fq 'type=semver,pattern={{version}}' "$workflow"
  grep -Fq 'type=sha' "$workflow"
  grep -Fq 'latest=false' "$workflow"
  ! grep -Fq 'pattern={{major}}' "$workflow"
  grep -Fq 'gh release view "$TAG"' "$workflow"
  grep -Fq "steps.existing.outputs.exists != 'true'" "$workflow"
  grep -Fq 'file: docker/apisix/Dockerfile' "$workflow"
  grep -Fq 'push: true' "$workflow"
  grep -Fq 'provenance: mode=max' "$workflow"
  grep -Fq 'sbom: true' "$workflow"
  grep -Fq 'subject-digest: ${{ steps.build.outputs.digest }}' "$workflow"
  grep -Fq 'push-to-registry: true' "$workflow"

  grep -Fq 'releases/generate-notes' "$workflow"
  grep -Fq 'gh release create "$TAG" --verify-tag' "$workflow"
  grep -Fq -- '--notes-file release-notes.md' "$workflow"
}

@test "target Docker assets live under docker/apisix" {
  root="$BATS_TEST_DIRNAME/.."
  for file in \
    docker/apisix/Dockerfile \
    docker/apisix/docker-compose.yml \
    docker/apisix/docker-compose.release.yml \
    docker/apisix/certwarden.env.example
  do
    [ -f "$root/$file" ]
  done
  for legacy in Dockerfile docker-compose.yml docker-compose.release.yml; do
    [ ! -e "$root/$legacy" ]
  done
}

@test "release compose override pulls the published image instead of building" {
  override="$BATS_TEST_DIRNAME/../docker/apisix/docker-compose.release.yml"
  [ -f "$override" ]
  grep -Fq 'ghcr.io/ppzxc/certwarden' "$override"
  grep -Fq 'CERTWARDEN_VERSION' "$override"
  grep -Fq 'build: !reset null' "$override"
}
