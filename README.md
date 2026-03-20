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
├── cluster-configs/
│   ├── dev/
│   │   ├── app-of-apps.yaml      # ArgoCD Application resources — one per component
│   │   └── values-override.yaml  # Dev environment overrides
│   └── prod/
│       ├── app-of-apps.yaml
│       └── values-override.yaml
│
├── cluster-nodes/
│   ├── grafana/values.yaml           # App-specific overrides only
│   ├── clickhouse/values.yaml
│   ├── victoriametrics/values.yaml
│   ├── tempo/values.yaml
│   └── otel-collector/values.yaml
│
└── helm-templates/
    └── common/
        ├── Chart.yaml
        ├── values.yaml            # Source of truth for all defaults
        └── templates/
            ├── deployment.yaml
            ├── service.yaml
            ├── configmap.yaml
            ├── serviceaccount.yaml
            ├── ingress.yaml
            ├── pvc.yaml
            └── _helpers.tpl
```

---

## Architecture

### Single Common Chart

`helm-templates/common` is the only Helm chart in this repo. All five applications
reference it as their ArgoCD source. There are no per-app `templates/` directories.

Each application is differentiated entirely through values files:

```
helm-templates/common/values.yaml          ← all defaults
  + cluster-nodes/<app>/values.yaml        ← app-specific overrides
    + cluster-configs/<env>/values-override.yaml  ← environment overrides
```

ArgoCD `Application` resources in `cluster-configs/<env>/app-of-apps.yaml` wire
these three layers together via `spec.source.helm.valueFiles`.

### Values Hierarchy

| Layer | File | Precedence |
|-------|------|-----------|
| Common defaults | `helm-templates/common/values.yaml` | Lowest |
| App overrides | `cluster-nodes/<app>/values.yaml` | Middle |
| Env overrides | `cluster-configs/<env>/values-override.yaml` | Highest |

**Rule:** Only set a value in `cluster-nodes/<app>/values.yaml` if it differs from
the common default. Only set a value in the env override if it differs from the
app-level value.

---

## Single-Click Install

### Prerequisites

1. A Kubernetes cluster with ArgoCD installed.
2. An ArgoCD project named `observability` (or edit `spec.project` in the
   `app-of-apps.yaml` files).
3. The target namespace pre-created:
   ```bash
   kubectl create namespace observability-dev   # or observability-prod
   ```
4. Required Secrets pre-created in the target namespace (see
   [Secrets](#secrets-reference) below).
5. The `REPO_URL` placeholder in `app-of-apps.yaml` replaced with your actual
   Git repository URL.

### Deploy

```bash
# Replace REPO_URL in the manifest first, then:
kubectl apply -f cluster-configs/dev/app-of-apps.yaml
```

ArgoCD will discover all five `Application` resources and begin reconciling the
full observability stack. Self-heal is enabled — any drift from the desired state
is corrected automatically.

---

## Adding a New Environment

1. Create a new directory: `cluster-configs/<env-name>/`
2. Copy and edit `values-override.yaml` from an existing environment:
   ```bash
   cp cluster-configs/dev/values-override.yaml cluster-configs/staging/values-override.yaml
   # Edit namespace, resources, ingress, and otel exporter toggles
   ```
3. Copy and edit `app-of-apps.yaml`:
   ```bash
   cp cluster-configs/dev/app-of-apps.yaml cluster-configs/staging/app-of-apps.yaml
   # Update: metadata.name suffix, environment label, valueFiles paths, destination.namespace
   ```
4. Pre-create required Secrets in the new namespace.
5. Apply:
   ```bash
   kubectl apply -f cluster-configs/staging/app-of-apps.yaml
   ```

---

## Enabling / Disabling OTel Exporters

All exporter routing is driven from `otelCollector.exporters` values. The collector
config YAML is auto-generated at render time — you never edit a raw OTel config file.

### Toggle an exporter

In `cluster-configs/<env>/values-override.yaml`:

```yaml
otelCollector:
  exporters:
    victoriametricsExternal:
      enabled: true
      endpoint: "https://external-vm.example.com/api/v1/write"
      auth:
        bearerTokenSecretRef: "vm-external-auth"   # pre-create this Secret
    awsAMP:
      enabled: false
```

### Auto-derived pipeline mapping

When `exporters: []` (empty, the default), pipelines are populated automatically:

| Pipeline | Auto-includes when enabled |
|----------|---------------------------|
| `metrics` | victoriametrics, victoriametricsExternal, awsCloudwatch, awsAMP, otlpGrpc |
| `traces` | tempo, otlpGrpc |
| `logs` | clickhouse, awsCloudwatch, otlpGrpc |

### Override pipelines manually

To override auto-derivation, provide an explicit exporter list:

```yaml
otelCollector:
  pipelines:
    metrics:
      exporters:
        - prometheusremotewrite/victoriametrics
        - prometheusremotewrite/awsamp
```

---

## Secrets Reference

All credentials use `secretRef` patterns. Secrets must be pre-created in the
target namespace before deploying. Never put secret values inline in values files.

| Secret name | Required by | Keys |
|-------------|-------------|------|
| `grafana-secrets` | Grafana | `admin-user`, `admin-password` |
| `clickhouse-secrets` | ClickHouse | `username`, `password` |
| `clickhouse-otel-auth` | otel-collector → ClickHouse exporter | `username`, `password` |
| `vm-external-auth` | otel-collector → victoriametricsExternal | `token` |
| `otlp-grpc-auth` | otel-collector → otlpGrpc (optional) | `token` |

### Example Secret creation

```bash
# Grafana admin credentials
kubectl create secret generic grafana-secrets \
  --from-literal=admin-user=admin \
  --from-literal=admin-password='<your-password>' \
  -n observability-dev

# ClickHouse credentials (used by ClickHouse pod and otel-collector)
kubectl create secret generic clickhouse-secrets \
  --from-literal=username=default \
  --from-literal=password='<your-password>' \
  -n observability-dev

kubectl create secret generic clickhouse-otel-auth \
  --from-literal=username=otel \
  --from-literal=password='<your-password>' \
  -n observability-dev

# External VictoriaMetrics bearer token (prod only)
kubectl create secret generic vm-external-auth \
  --from-literal=token='<your-bearer-token>' \
  -n observability-prod
```

### AWS AMP (Amazon Managed Prometheus)

AWS AMP uses IAM for auth. No Secret is needed. Instead, annotate the
ServiceAccount with your IRSA role ARN in the env override:

```yaml
serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: arn:aws:iam::ACCOUNT_ID:role/amp-write-role
```

---

## Linting

```bash
# Lint the chart with app-specific values
helm lint helm-templates/common \
  -f cluster-nodes/grafana/values.yaml \
  -f cluster-configs/dev/values-override.yaml

helm lint helm-templates/common \
  -f cluster-nodes/otel-collector/values.yaml \
  -f cluster-configs/prod/values-override.yaml
```

---

## Extending the Chart

### Add a new configurable field

1. Add the field with a default and inline documentation to
   `helm-templates/common/values.yaml`.
2. Reference it in the appropriate template file.
3. Override it in `cluster-nodes/<app>/values.yaml` only if the app needs a
   non-default value.

### Add a new OTel exporter

1. Add an entry under `otelCollector.exporters` in `values.yaml`:
   ```yaml
   myExporter:
     enabled: false
     endpoint: ""
   ```
2. Add its config stanza to the `common.otelExportersBlock` define in
   `templates/_helpers.tpl`.
3. Add it to the appropriate pipeline mapping in
   `common.otelPipelineExporters`.
4. Enable it per environment in `cluster-configs/<env>/values-override.yaml`.
