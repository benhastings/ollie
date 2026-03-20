# Observability Stack — Helm Chart Suite

A production-grade, multi-environment Helm chart suite that deploys a complete
observability stack via ArgoCD App-of-Apps.

## Components

| App | Role | Default Port |
|-----|------|-------------|
| **Grafana** | Dashboards and visualization | 3000 |
| **ClickHouse** | Long-term log/event storage | 8123 |
| **VictoriaMetrics** | Metrics storage and query (remoteWrite) | 8428 |
| **Tempo** | Distributed tracing backend | 3200 |
| **otel-collector** | Telemetry ingestion and fan-out routing | 4317 |

---

## Repository Structure

```
.
├── charts/                            # Individual application Helm charts
│   ├── grafana/
│   │   ├── Chart.yaml                 # Depends on helm-templates/common
│   │   ├── values.yaml                # App-specific configuration
│   │   └── templates/                 # Thin wrappers — call common defines
│   │       ├── deployment.yaml        # {{- include "common.deployment" . }}
│   │       ├── service.yaml
│   │       ├── configmap.yaml
│   │       ├── serviceaccount.yaml
│   │       ├── ingress.yaml
│   │       └── pvc.yaml
│   ├── clickhouse/
│   ├── victoriametrics/
│   ├── tempo/
│   └── otel-collector/
│
├── cluster-configs/
│   ├── dev/
│   │   └── app-of-apps.yaml           # ArgoCD Applications — dev env
│   ├── prod/
│   │   └── app-of-apps.yaml           # ArgoCD Applications — prod env
│   └── overrides/
│       ├── values-dev.yaml            # Dev environment overrides
│       └── values-prod.yaml           # Prod environment overrides
│
└── helm-templates/
    └── common/
        ├── Chart.yaml                 # type: library
        ├── values.yaml                # Global defaults — source of truth
        └── templates/
            ├── _helpers.tpl           # name / label / namespace helpers
            ├── _deployment.tpl        # define "common.deployment"
            ├── _service.tpl           # define "common.service"
            ├── _configmap.tpl         # define "common.configmap"
            ├── _serviceaccount.tpl    # define "common.serviceaccount"
            ├── _ingress.tpl           # define "common.ingress"
            └── _pvc.tpl               # define "common.pvc"
```

---

## Architecture

### Three-tier values hierarchy

| Tier | File | Role | Precedence |
|------|------|------|-----------|
| 1 — Global defaults | `helm-templates/common/values.yaml` | All supported fields with sensible defaults. Source of truth for what each field does. | Reference |
| 2 — App config | `charts/<app>/values.yaml` | App-specific values (image, ports, probes, OTel config). Auto-loaded by Helm as chart defaults. | Base |
| 3 — Env overrides | `cluster-configs/overrides/values-<env>.yaml` | Environment-specific overrides (namespace, resources, external exporters). Applied via ArgoCD `valueFiles`. | Highest |

**Precedence:** app chart defaults < env override file.

The app chart's `values.yaml` is self-contained and correct on its own. The env
override only changes what differs between environments (namespace, resource sizes,
which OTel exporters are active).

### Library chart

`helm-templates/common` is a **Helm library chart** (`type: library`). It provides:

- Shared template definitions (`_deployment.tpl`, `_service.tpl`, …) callable from
  any app chart via `{{- include "common.deployment" . }}`
- Documented global defaults in `values.yaml` — the canonical reference for every
  supported field

Each app chart in `charts/` lists `common` as a dependency. Running
`helm dependency update charts/<app>` packages the library and makes its templates
available. Each app chart's `templates/` contains only thin one-liner wrappers.

### Dependency setup

```bash
# Run once per app chart (or after updating Chart.yaml)
for app in grafana clickhouse victoriametrics tempo otel-collector; do
  helm dependency update charts/$app
done
```

Commit the generated `Chart.lock` files. The `charts/*/charts/` tarballs are
gitignored.

---

## Single-click install

### Prerequisites

1. Kubernetes cluster with ArgoCD installed.
2. ArgoCD project named `observability` (or edit `spec.project` in the
   `app-of-apps.yaml` files).
3. Target namespace:
   ```bash
   kubectl create namespace observability-dev   # or observability-prod
   ```
4. Required Secrets pre-created in the target namespace (see [Secrets](#secrets-reference)).
5. `REPO_URL` replaced with your actual Git repository URL in the
   `app-of-apps.yaml` files.
6. `helm dependency update` run for each app chart (or `Chart.lock` committed).

### Deploy

```bash
kubectl apply -f cluster-configs/dev/app-of-apps.yaml
```

ArgoCD reconciles all five `Application` resources and self-heals any drift.

---

## Adding a new environment

1. Create `cluster-configs/overrides/values-<env>.yaml` by copying from an
   existing env and adjusting namespace, resources, and OTel exporter toggles.
2. Create `cluster-configs/<env>/app-of-apps.yaml` by copying from `dev/` and
   updating `metadata.name` suffixes, `environment` labels,
   `valueFiles` paths, and `destination.namespace`.
3. Pre-create the required Secrets in the new namespace.
4. Apply: `kubectl apply -f cluster-configs/<env>/app-of-apps.yaml`

---

## Enabling / disabling OTel exporters

All exporter routing is driven from values — the OTel collector config YAML is
auto-generated at render time.

### Toggle in an env override

`cluster-configs/overrides/values-prod.yaml`:
```yaml
otelCollector:
  exporters:
    victoriametricsExternal:
      enabled: true
      endpoint: "https://external-vm.example.com/api/v1/write"
      auth:
        bearerTokenSecretRef: "vm-external-auth"
    awsAMP:
      enabled: true
      endpoint: "https://aps-workspaces.us-east-1.amazonaws.com/..."
      region: "us-east-1"
```

### Auto-derived pipeline mapping

When a pipeline's `exporters` list is empty (the default), the active exporters
are derived automatically:

| Pipeline | Auto-populated from |
|----------|---------------------|
| `metrics` | victoriametrics, victoriametricsExternal, awsCloudwatch, awsAMP, otlpGrpc |
| `traces` | tempo, otlpGrpc |
| `logs` | clickhouse, awsCloudwatch, otlpGrpc |

Override by providing an explicit list:
```yaml
otelCollector:
  pipelines:
    metrics:
      exporters:
        - prometheusremotewrite/victoriametrics
        - prometheusremotewrite/awsamp
```

---

## Secrets reference

All credentials use `secretRef`/`envFrom` — never inline values. Pre-create
these Secrets in the target namespace before deploying.

| Secret name | Required by | Keys |
|-------------|-------------|------|
| `grafana-secrets` | Grafana | `admin-user`, `admin-password` |
| `clickhouse-secrets` | ClickHouse | `username`, `password` |
| `clickhouse-otel-auth` | otel-collector → ClickHouse exporter | `username`, `password` |
| `vm-external-auth` | otel-collector → victoriametricsExternal | `token` |
| `otlp-grpc-auth` | otel-collector → otlpGrpc (optional) | `token` |

```bash
kubectl create secret generic grafana-secrets \
  --from-literal=admin-user=admin \
  --from-literal=admin-password='<password>' \
  -n observability-dev

kubectl create secret generic clickhouse-secrets \
  --from-literal=username=default \
  --from-literal=password='<password>' \
  -n observability-dev

kubectl create secret generic clickhouse-otel-auth \
  --from-literal=username=otel \
  --from-literal=password='<password>' \
  -n observability-dev
```

AWS AMP auth uses IRSA — annotate the otel-collector `serviceAccount` in the
env override:
```yaml
serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: arn:aws:iam::ACCOUNT_ID:role/amp-write-role
```

---

## Linting

```bash
# Update dependencies first
helm dependency update charts/grafana

# Lint with env override
helm lint charts/grafana -f cluster-configs/overrides/values-dev.yaml
helm lint charts/otel-collector -f cluster-configs/overrides/values-prod.yaml

# Template render (dry-run)
helm template grafana charts/grafana -f cluster-configs/overrides/values-dev.yaml
```

---

## Extending the chart

### Add a field to all apps

1. Add the field with default + documentation to `helm-templates/common/values.yaml`.
2. Reference it in the appropriate `_*.tpl` template in `helm-templates/common/templates/`.
3. Update any app chart's `values.yaml` that needs a non-default value.

### Add a new OTel exporter

1. Add an entry under `otelCollector.exporters` in `charts/otel-collector/values.yaml`
   and `helm-templates/common/values.yaml`.
2. Add its config stanza to `common.otelExportersBlock` in
   `helm-templates/common/templates/_helpers.tpl`.
3. Add it to the auto-derivation logic in `common.otelPipelineExporters`.
4. Enable it per environment in `cluster-configs/overrides/values-<env>.yaml`.

### Add a new app chart

```bash
mkdir -p charts/myapp/templates
cd charts/myapp

# Create Chart.yaml with common as dependency, values.yaml with app config,
# and thin template wrappers (copy from charts/grafana/templates/)
helm dependency update .
```
