KUBECONFORM_VERSION ?= 0.6.7
CRD_CATALOG_URL    := https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json

KUBECONFORM_SCHEMA_ARGS := \
	-schema-location default \
	-schema-location '$(CRD_CATALOG_URL)' \
	-ignore-missing-schemas \
	-strict \
	-summary

APP_CHARTS := $(wildcard cluster-nodes/*)

# ── Aggregate targets ─────────────────────────────────────────────────────────

.PHONY: all format lint validate ci

## Run the full CI pipeline locally (format → lint → validate).
all: format lint validate

## Alias for all — matches the CI stage order.
ci: all

# ── Format ────────────────────────────────────────────────────────────────────

.PHONY: format format-prettier format-yamllint

## Run all format checks.
format: format-prettier format-yamllint

## Check YAML formatting with Prettier. To auto-fix: make fmt
format-prettier:
	@echo "==> prettier --check"
	npx prettier --check \
		"cluster-nodes/**/values.yaml" \
		"cluster-nodes/**/Chart.yaml" \
		"helm-templates/**/values.yaml" \
		"helm-templates/**/Chart.yaml" \
		"cluster-configs/**/*.yaml"

## Auto-fix YAML formatting with Prettier.
fmt:
	@echo "==> prettier --write"
	npx prettier --write \
		"cluster-nodes/**/values.yaml" \
		"cluster-nodes/**/Chart.yaml" \
		"helm-templates/**/values.yaml" \
		"helm-templates/**/Chart.yaml" \
		"cluster-configs/**/*.yaml"

## Lint YAML files with yamllint.
format-yamllint:
	@echo "==> yamllint"
	yamllint -c .yamllint.yaml \
		cluster-nodes/*/values.yaml \
		cluster-nodes/*/Chart.yaml \
		helm-templates/common/values.yaml \
		helm-templates/common/Chart.yaml \
		cluster-configs/

# ── Lint ──────────────────────────────────────────────────────────────────────

.PHONY: lint lint-helm deps

## Run all lint checks.
lint: deps lint-helm

## Resolve local file:// dependencies for all app charts.
deps:
	@echo "==> helm dependency update"
	@for chart in $(APP_CHARTS); do \
		echo "    $$chart"; \
		helm dependency update "$$chart"; \
	done

## Helm lint all charts (app charts + app-of-apps, dev + prod values).
lint-helm: deps
	@echo "==> helm lint — app charts (dev)"
	@failed=0; \
	for chart in $(APP_CHARTS); do \
		echo "    $$(basename $$chart)"; \
		helm lint --strict "$$chart" \
			-f cluster-configs/overrides/values-dev.yaml || failed=1; \
	done; \
	exit $$failed
	@echo "==> helm lint — app-of-apps (dev)"
	helm lint --strict cluster-configs/app-of-apps/ \
		-f cluster-configs/overrides/values-dev.yaml
	@echo "==> helm lint — app-of-apps (prod)"
	helm lint --strict cluster-configs/app-of-apps/ \
		-f cluster-configs/overrides/values-prod.yaml

# ── Validate ──────────────────────────────────────────────────────────────────

.PHONY: validate validate-kubeconform install-kubeconform

## Run all validation checks.
validate: validate-kubeconform

## Render all charts and validate manifests with kubeconform.
validate-kubeconform: deps
	@command -v kubeconform >/dev/null 2>&1 || { \
		echo "kubeconform not found — run: make install-kubeconform"; exit 1; }
	@failed=0; \
	\
	echo "==> kubeconform — app charts (dev)"; \
	for chart in $(APP_CHARTS); do \
		name=$$(basename "$$chart"); \
		echo "    $$name"; \
		helm template "$$name" "$$chart" \
			-f cluster-configs/overrides/values-dev.yaml \
			| kubeconform $(KUBECONFORM_SCHEMA_ARGS) || failed=1; \
	done; \
	\
	echo "==> kubeconform — app charts (prod)"; \
	for chart in $(APP_CHARTS); do \
		name=$$(basename "$$chart"); \
		echo "    $$name"; \
		helm template "$$name" "$$chart" \
			-f cluster-configs/overrides/values-prod.yaml \
			| kubeconform $(KUBECONFORM_SCHEMA_ARGS) || failed=1; \
	done; \
	\
	echo "==> kubeconform — app-of-apps (dev)"; \
	helm template observability-dev cluster-configs/app-of-apps/ \
		-f cluster-configs/overrides/values-dev.yaml \
		| kubeconform $(KUBECONFORM_SCHEMA_ARGS) || failed=1; \
	\
	echo "==> kubeconform — app-of-apps (prod)"; \
	helm template observability-prod cluster-configs/app-of-apps/ \
		-f cluster-configs/overrides/values-prod.yaml \
		| kubeconform $(KUBECONFORM_SCHEMA_ARGS) || failed=1; \
	\
	exit $$failed

## Install kubeconform to /usr/local/bin (Linux/macOS, detects arch).
install-kubeconform:
	@OS=$$(uname -s | tr '[:upper:]' '[:lower:]'); \
	ARCH=$$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/;s/arm64/arm64/'); \
	ARCHIVE="kubeconform-$${OS}-$${ARCH}.tar.gz"; \
	echo "==> downloading kubeconform v$(KUBECONFORM_VERSION) ($${OS}/$${ARCH})"; \
	curl -sSL \
		"https://github.com/yannh/kubeconform/releases/download/v$(KUBECONFORM_VERSION)/$${ARCHIVE}" \
		| tar xz -C /usr/local/bin kubeconform; \
	echo "    installed $$(kubeconform -v)"

# ── Help ──────────────────────────────────────────────────────────────────────

.PHONY: help

## Print this help.
help:
	@awk '/^##/{doc=substr($$0,4)} /^[a-zA-Z_-]+:/{if(doc) printf "  \033[36m%-22s\033[0m %s\n", $$1, doc; doc=""}' $(MAKEFILE_LIST)

.DEFAULT_GOAL := help
