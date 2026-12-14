SHELL := /bin/sh
.DEFAULT_GOAL := help

BATS_VERSION := v1.11.0
BATS_DIR := .cache/bats-core
BATS := $(BATS_DIR)/bin/bats

.PHONY: help
help:
	@printf '%s\n' \
		'Usage: make <target>' \
		'' \
		'Targets:' \
		'  make help        Show this help' \
		'  make lint        Run all linters' \
		'  make test        Run shell and Bats tests' \
		'  make test-image  Build and inspect the Docker image' \
		'  make test-e2e    Run the Docker Compose end-to-end test' \
		'  make test-e2e-cluster' \
		'                   Run the three-Node single-host cluster end-to-end test' \
		'  make test-e2e-cluster-restart' \
		'                   Run the #23 cluster restart matrix' \
		'  make test-e2e-cluster-nightly' \
		'                   Run the full nightly/manual cluster matrix' \
		'  make test-e2e-coverage' \
		'                   Write the tiered E2E coverage report' \
		'  make ci          Run lint, test, image, and end-to-end checks' \
		'  make clean       Remove downloaded test tools and caches'

.PHONY: lint
lint:
	sh scripts/lint.sh

.PHONY: test
test: $(BATS)
	sh tests/skeleton.sh
	sh tests/node_template.sh
	sh tests/cluster_topology.sh
	sh tests/cluster_scenarios.sh
	sh tests/etcd_checksum_gate.sh
	sh tests/makefile.sh
	$(BATS) tests/*.bats

.PHONY: test-image
test-image:
	sh tests/image_pin.sh

.PHONY: test-e2e
test-e2e:
	sh tests/e2e/run.sh

.PHONY: test-e2e-cluster
test-e2e-cluster:
	sh tests/e2e/cluster/run.sh

.PHONY: test-e2e-cluster-restart
test-e2e-cluster-restart:
	sh tests/e2e/cluster/run.sh restart-matrix

.PHONY: test-e2e-cluster-nightly
test-e2e-cluster-nightly:
	CW_E2E_NIGHTLY_INCLUDE_MANUAL="$${CW_E2E_NIGHTLY_INCLUDE_MANUAL:-1}" \
		sh tests/e2e/cluster/run.sh nightly

.PHONY: test-e2e-coverage
test-e2e-coverage:
	sh tests/e2e/coverage.sh

.PHONY: ci
ci: lint test test-image test-e2e test-e2e-cluster
.NOTPARALLEL: ci

.PHONY: clean
clean:
	rm -rf .cache

$(BATS):
	rm -rf "$(BATS_DIR).tmp"
	git clone --depth 1 --branch $(BATS_VERSION) \
		https://github.com/bats-core/bats-core.git "$(BATS_DIR).tmp"
	rm -rf "$(BATS_DIR)"
	mv "$(BATS_DIR).tmp" "$(BATS_DIR)"
