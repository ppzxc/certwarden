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
