CHART ?=

# Values that chart-testing installs with. Some charts need them to render.
CI_VALUES = $(if $(wildcard charts/$(CHART)/ci/install-values.yaml),-f charts/$(CHART)/ci/install-values.yaml)

# ── Dependencies ─────────────────────────────────────────────────────────────
# Rebuilt on every run, so no stale copy of a library chart is used.
.PHONY: chart-dependencies
chart-dependencies: ## Build each chart's dependencies from its Chart.lock
	@for chart in charts/*/; do \
		out="$$(helm dependency build --skip-refresh "$$chart" 2>&1)" || { printf '%s\n' "$$out" >&2; exit 1; }; \
	done

# ── Lint ─────────────────────────────────────────────────────────────────────
.PHONY: lint
lint: lint-charts lint-scripts ## Lint charts and scripts

.PHONY: lint-charts
lint-charts: chart-dependencies ## Lint all Helm charts (or one: make lint-charts CHART=mcp-server)
ifdef CHART
	helm lint charts/$(CHART)
else
	@for chart in charts/*/; do \
		echo "==> Linting $$chart"; \
		helm lint "$$chart" || exit 1; \
	done
endif

.PHONY: lint-scripts
lint-scripts: ## Lint shell scripts with shellcheck
	@echo "==> Running shellcheck..."
	shellcheck -x -P scripts scripts/*.sh scripts/tests/*.sh

# ── Template ─────────────────────────────────────────────────────────────────
.PHONY: template
template: chart-dependencies ## Render templates (make template CHART=mcp-server)
ifndef CHART
	$(error CHART is required. Usage: make template CHART=mcp-server)
endif
	helm template test charts/$(CHART) $(CI_VALUES)

# ── Unit Tests ───────────────────────────────────────────────────────────────
.PHONY: test
test: chart-dependencies ## Run helm-unittest (all charts or one: make test CHART=mcp-server)
ifdef CHART
	helm unittest charts/$(CHART)
else
	@for chart in charts/*/; do \
		if [ -d "$$chart/tests" ]; then \
			echo "==> Testing $$chart"; \
			helm unittest "$$chart" || exit 1; \
		fi; \
	done
endif

# ── CT Lint (chart-testing) ──────────────────────────────────────────────────
.PHONY: ct-lint
ct-lint: ## Run chart-testing lint against changed charts
	ct lint --config ct.yaml

# ── Skill Check ──────────────────────────────────────────────────────────────
.PHONY: check-skills
check-skills: ## Test the skill checker, then check .agents/skills and .claude/skills
	bash scripts/tests/test-check-skills.sh
	bash scripts/check-skills.sh

# ── Shared Chart Files ───────────────────────────────────────────────────────
.PHONY: sync-shared-chart-files
sync-shared-chart-files: ## Copy the files every chart shares from their sources
	bash scripts/sync-shared-chart-files.sh

.PHONY: check-shared-chart-files
check-shared-chart-files: ## Test the sync script, then check that the shared chart files are in step
	bash scripts/tests/test-sync-shared-chart-files.sh
	bash scripts/sync-shared-chart-files.sh --check

.PHONY: test-product-chart-values
test-product-chart-values: ## Test product chart values with the helm binary
	bash scripts/tests/test-product-chart-values.sh

# ── Preset Check ─────────────────────────────────────────────────────────────
.PHONY: check-presets
check-presets: chart-dependencies ## Test the preset checker, then lint, render and check every chart preset
	bash scripts/tests/test-check-presets.sh
	bash scripts/check-presets.sh

# ── Release Check ────────────────────────────────────────────────────────────
.PHONY: check-release-notes
check-release-notes: ## Test the release notes checker, then check that each chart version has its notes
	bash scripts/tests/test-check-release-notes.sh
	bash scripts/check-release-notes.sh

.PHONY: test-set-release-notes
test-set-release-notes: ## Test the script that sets the notes of each chart's GitHub release
	bash scripts/tests/test-set-release-notes.sh

.PHONY: test-list-unpublished-charts
test-list-unpublished-charts: ## Test the script that lists unpublished chart versions
	bash scripts/tests/test-list-unpublished-charts.sh

.PHONY: test-summarize-unpublished-charts
test-summarize-unpublished-charts: ## Test the script that summarizes what a release would publish
	bash scripts/tests/test-summarize-unpublished-charts.sh

.PHONY: test-publish-chart-oci
test-publish-chart-oci: ## Test the script that publishes and signs a chart on an OCI registry
	bash scripts/tests/test-publish-chart-oci.sh

.PHONY: test-package-unpublished-charts
test-package-unpublished-charts: ## Test the script that packages what a release uploads and indexes
	bash scripts/tests/test-package-unpublished-charts.sh

.PHONY: test-chart-provenance
test-chart-provenance: ## Test native Helm signing and verification with disposable GnuPG keys
	bash scripts/tests/test-chart-provenance.sh

# ── Scheduled Checks ─────────────────────────────────────────────────────────
.PHONY: test-pull-published-charts
test-pull-published-charts: ## Test the script that compares the published charts with their tags (needs helm, git, jq and ruby)
	bash scripts/tests/test-pull-published-charts.sh

.PHONY: test-check-chart-images
test-check-chart-images: ## Test the script that scans the pinned images and compares their digests (needs ruby and jq)
	bash scripts/tests/test-check-chart-images.sh

.PHONY: test-list-chart-images
test-list-chart-images: ## Test the script that lists the images every chart pins (needs ruby)
	bash scripts/tests/test-list-chart-images.sh

.PHONY: test-report-scheduled-failure
test-report-scheduled-failure: ## Test the script that keeps an issue for a failed scheduled check (needs jq)
	bash scripts/tests/test-report-scheduled-failure.sh

.PHONY: test-write-vulnerability-reports
test-write-vulnerability-reports: ## Test the script that writes the vulnerability report pages (needs ruby)
	bash scripts/tests/test-write-vulnerability-reports.sh

.PHONY: test-publish-vulnerability-reports
test-publish-vulnerability-reports: ## Test the script that puts the report pages on the reports branch (needs git, jq and ruby)
	bash scripts/tests/test-publish-vulnerability-reports.sh

# ── Image Updates ────────────────────────────────────────────────────────────
.PHONY: test-list-image-releases
test-list-image-releases: ## Test the script that lists newer releases of a pinned image (needs jq and ruby)
	bash scripts/tests/test-list-image-releases.sh

.PHONY: test-record-image-release
test-record-image-release: ## Test the script that records each release on an issue (needs jq and ruby)
	bash scripts/tests/test-record-image-release.sh

.PHONY: test-propose-image-update
test-propose-image-update: ## Test the script that puts an image update on a branch (needs git, jq and ruby)
	bash scripts/tests/test-propose-image-update.sh

.PHONY: test-update-chart-image
test-update-chart-image: ## Test the script that moves every chart to a new image (needs helm, git and ruby)
	bash scripts/tests/test-update-chart-image.sh

# ── Helm Test Script ─────────────────────────────────────────────────────────
.PHONY: test-mcp-check
test-mcp-check: ## Test the mcp-server helm test script against a mock server (needs node)
	bash scripts/tests/test-mcp-server-helm-test.sh

# ── Dependency Alias ─────────────────────────────────────────────────────────
.PHONY: test-alias
test-alias: chart-dependencies ## Test mcp-server as an aliased dependency
	bash scripts/tests/test-mcp-server-alias.sh

# ── Hardened Images ──────────────────────────────────────────────────────────
.PHONY: check-hardened-images
check-hardened-images: ## Test the image checker, then check the files of each image in images/ (needs ruby and git)
	bash scripts/tests/test-check-hardened-images.sh
	bash scripts/check-hardened-images.sh

.PHONY: test-publish-hardened-image
test-publish-hardened-image: ## Test the script that publishes and signs a hardened image (needs jq)
	bash scripts/tests/test-publish-hardened-image.sh

.PHONY: test-hardened-image
test-hardened-image: ## Build one image and run it as the charts do (make test-hardened-image IMAGE=mcp-atlassian; needs docker and node)
ifndef IMAGE
	$(error IMAGE is required. Usage: make test-hardened-image IMAGE=mcp-atlassian)
endif
	docker buildx build --load --tag hardened-images/$(IMAGE):test images/$(IMAGE)
	bash scripts/test-hardened-image.sh $(IMAGE) hardened-images/$(IMAGE):test

.PHONY: test-hardened-image-rejections
test-hardened-image-rejections: ## Check that the image test rejects broken images (needs docker and node)
	bash scripts/tests/test-hardened-image-rejections.sh

# ── Kind Install Script ──────────────────────────────────────────────────────
.PHONY: test-install-charts
test-install-charts: ## Test the kind install and upgrade script against stubs (needs jq)
	bash scripts/tests/test-install-charts-on-kind.sh

# ── Kind Test ────────────────────────────────────────────────────────────────
.PHONY: kind-test
kind-test: chart-dependencies ## Install chart into kind cluster (make kind-test CHART=mcp-server)
ifndef CHART
	$(error CHART is required. Usage: make kind-test CHART=mcp-server)
endif
	@clusters="$$(kind get clusters 2>/dev/null || true)"; \
	if ! printf '%s\n' "$$clusters" | grep -qx mcp-helm-test; then \
		echo "==> Creating kind cluster..."; \
		kind create cluster --name mcp-helm-test; \
	fi
	helm upgrade --install test-$(CHART) charts/$(CHART) $(CI_VALUES) \
		--kube-context kind-mcp-helm-test \
		--namespace mcp-test --create-namespace \
		--wait --timeout 120s
	@echo "==> Chart $(CHART) installed successfully"

.PHONY: kind-teardown
kind-teardown: ## Delete kind test cluster
	kind delete cluster --name mcp-helm-test

# ── CI ───────────────────────────────────────────────────────────────────────
.PHONY: ci
ci: lint test test-mcp-check test-alias check-shared-chart-files test-product-chart-values test-install-charts test-pull-published-charts test-list-unpublished-charts test-summarize-unpublished-charts test-publish-chart-oci test-package-unpublished-charts test-chart-provenance test-set-release-notes test-check-chart-images test-list-chart-images test-report-scheduled-failure test-write-vulnerability-reports test-publish-vulnerability-reports test-list-image-releases test-record-image-release test-propose-image-update test-update-chart-image check-skills check-presets check-release-notes check-hardened-images test-publish-hardened-image ## Run lint + unit + script + skill + preset + shared file + release notes + image checks (CI shortcut)

# ── Help ─────────────────────────────────────────────────────────────────────
.PHONY: help
help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-15s\033[0m %s\n", $$1, $$2}'

.DEFAULT_GOAL := help
