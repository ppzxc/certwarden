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
		'  make test-e2e-full' \
		'                   Run lint, tests, single-Node E2E, cluster nightly, and strict coverage' \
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

.PHONY: test-e2e-full
test-e2e-full: $(BATS)
	@set +e; \
	first_failure=0; \
	record_failure() { \
		if [ "$$1" -ne 0 ] && [ "$$first_failure" -eq 0 ]; then \
			first_failure=$$1; \
		fi; \
	}; \
	sh scripts/lint.sh; \
	record_failure $$?; \
	test_rc=0; \
	sh tests/skeleton.sh || test_rc=$$?; \
	if [ "$$test_rc" -eq 0 ]; then \
		sh tests/node_template.sh || test_rc=$$?; \
	fi; \
	if [ "$$test_rc" -eq 0 ]; then \
		sh tests/cluster_topology.sh || test_rc=$$?; \
	fi; \
	if [ "$$test_rc" -eq 0 ]; then \
		sh tests/cluster_scenarios.sh || test_rc=$$?; \
	fi; \
	if [ "$$test_rc" -eq 0 ]; then \
		sh tests/etcd_checksum_gate.sh || test_rc=$$?; \
	fi; \
	if [ "$$test_rc" -eq 0 ]; then \
		sh tests/makefile.sh || test_rc=$$?; \
	fi; \
	if [ "$$test_rc" -eq 0 ]; then \
		$(BATS) tests/*.bats || test_rc=$$?; \
	fi; \
	record_failure $$test_rc; \
	evidence_root=$${CW_E2E_EVIDENCE_ROOT:-.e2e-evidence}; \
	mkdir -p "$$evidence_root"; \
	if [ "$$test_rc" -eq 0 ]; then bats_result=success; else bats_result=failure; fi; \
	bats_result_file=$$(mktemp "$$evidence_root/bats-result.XXXXXX.json"); \
	bats_result_rc=$$?; \
	record_failure $$bats_result_rc; \
	if [ "$$bats_result_rc" -eq 0 ]; then \
		printf '{"result":"%s","tier":"bats"}\n' "$$bats_result" \
			> "$$bats_result_file"; \
		record_failure $$?; \
	fi; \
	single_run=; \
	CW_E2E_PEBBLE_PORT=46400 \
	CW_E2E_PEBBLE_MGMT_PORT=46401 \
	CW_E2E_CHALLTESTSRV_DNS_PORT=48453 \
	CW_E2E_CHALLTESTSRV_HTTP_PORT=48455 \
	CW_E2E_ETCD_PORT=42779 \
	CW_E2E_APISIX_ADMIN_PORT=49580 \
	CW_E2E_APISIX_SSL_PORT=49843 \
	sh tests/e2e/run.sh all; \
	single_rc=$$?; \
	record_failure $$single_rc; \
	if [ -f "$$evidence_root/current" ]; then \
		single_run=$$(cat "$$evidence_root/current"); \
		if [ ! -d "$$single_run" ]; then single_run=; fi; \
	fi; \
	if [ "$$single_rc" -eq 0 ]; then single_result=success; else single_result=failure; fi; \
	single_result_file=$$(mktemp "$$evidence_root/single-result.XXXXXX"); \
	single_result_write_rc=$$?; \
	record_failure $$single_result_write_rc; \
	if [ "$$single_result_write_rc" -eq 0 ]; then \
		printf '%s\n' "$$single_result" > "$$single_result_file"; \
		record_failure $$?; \
	fi; \
	cluster_run=; \
	CW_E2E_NIGHTLY_INCLUDE_MANUAL=1 \
	CW_E2E_PEBBLE_PORT=35000 \
	CW_E2E_PEBBLE_MGMT_PORT=36000 \
	CW_E2E_CHALLTESTSRV_DNS_PORT=39053 \
	CW_E2E_CHALLTESTSRV_HTTP_PORT=39055 \
	CW_E2E_ETCD1_PORT=33379 \
	CW_E2E_ETCD2_PORT=33380 \
	CW_E2E_ETCD3_PORT=33381 \
	CW_E2E_APISIX1_ADMIN_PORT=40180 \
	CW_E2E_APISIX2_ADMIN_PORT=40181 \
	CW_E2E_APISIX3_ADMIN_PORT=40182 \
	CW_E2E_APISIX1_SSL_PORT=40343 \
	CW_E2E_APISIX2_SSL_PORT=40344 \
	CW_E2E_APISIX3_SSL_PORT=40345 \
	sh tests/e2e/cluster/run.sh nightly; \
	cluster_rc=$$?; \
	record_failure $$cluster_rc; \
	if [ -f "$$evidence_root/cluster-current" ]; then \
		cluster_run=$$(cat "$$evidence_root/cluster-current"); \
		if [ ! -d "$$cluster_run" ]; then cluster_run=; fi; \
	fi; \
	if [ "$$cluster_rc" -eq 0 ]; then cluster_result=success; else cluster_result=failure; fi; \
	cluster_result_file=$$(mktemp "$$evidence_root/cluster-result.XXXXXX"); \
	cluster_result_write_rc=$$?; \
	record_failure $$cluster_result_write_rc; \
	if [ "$$cluster_result_write_rc" -eq 0 ]; then \
		printf '%s\n' "$$cluster_result" > "$$cluster_result_file"; \
		record_failure $$?; \
	fi; \
	set -- --bats-result "$$bats_result_file" \
		--require-executed bats,single-node,cluster-pr,cluster-nightly,cluster-manual; \
	if [ -n "$$single_run" ]; then \
		set -- "$$@" --single-run "$$single_run"; \
	fi; \
	if [ -n "$$single_result_file" ]; then \
		set -- "$$@" --single-result "$$single_result_file"; \
	fi; \
	if [ -n "$$cluster_run" ]; then \
		set -- "$$@" --cluster-run "$$cluster_run"; \
	fi; \
	if [ -n "$$cluster_result_file" ]; then \
		set -- "$$@" --cluster-result "$$cluster_result_file"; \
	fi; \
	sh tests/e2e/coverage.sh "$$@"; \
	record_failure $$?; \
	exit $$first_failure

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
