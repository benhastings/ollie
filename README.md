# Observability Stack — Helm Chart Library

A production-grade, multi-environment Helm chart library for a complete
observability stack, designed to be consumed by sysadmins from their own
separately git-tracked cluster config repositories.

## Components

| App | Role | Default Port |
|-----|------|-------------|
| **Grafana** | Dashboards and visualization | 3000 |
| **ClickHouse** | Long-term log/event/distributed tracing storage | 8123 |
| **VictoriaMetrics** | Metrics storage and query (remoteWrite) | 8428 |
| **Tempo** | Distributed tracing backend | 3200 |
| **otel-collector** | Telemetry ingestion and fan-out routing | 4317 |

---

## Repository Structure

```
.
├── cluster-nodes/                     # Individual application Helm charts
│   ├── grafana/
│   │   ├── Chart.yaml                 # Depends on helm-templates/common
│   │   ├── values.yaml                # App-specific configuration (complete)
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
├── cluster-configs/                   # Example sysadmin config (see below)
│   ├── dev/
│   │   └── app-of-apps.yaml
│   ├── prod/
│   │   └── app-of-apps.yaml
│   └── overrides/
│       ├── values-dev.yaml            # ← the only file you edit day-to-day
│       └── values-prod.yaml
│
└── helm-templates/
    └── common/
        ├── Chart.yaml                 # type: library
        ├── values.yaml                # Global defaults — canonical reference
        └── templates/
            ├── _helpers.tpl
            ├── _deployment.tpl        # define "common.deployment"
            ├── _service.tpl
            ├── _configmap.tpl
            ├── _serviceaccount.tpl
            ├── _ingress.tpl
            └── _pvc.tpl
```

---

## Two-repo model (recommended)

This repository is the **chart library**. Sysadmins maintain a **separate config
repo** that contains only the files they own:

```
your-cluster-configs/          ← your git repo, tracked independently
├── app-of-apps.yaml           ← copy from cluster-configs/dev/ and customise
├── values-dev.yaml            ← the only file you edit day-to-day
└── values-prod.yaml
```

The app-of-apps files use ArgoCD **multi-source** to wire the two repos together:
- **Source 1** — `CHARTS_REPO_URL` — this library repo, path `cluster-nodes/<app>`
- **Source 2** — `VALUES_REPO_URL` — your config repo, provides the `$values` ref

Replace both placeholders in your copy of app-of-apps before applying.
When the chart library and configs live in the same repo, set both to the same URL.

---

## Day-to-day workflow

```
1.  kubectl apply -f app-of-apps.yaml
        ↓
2.  Something is wrong (namespace, resource limits, exporter endpoint, …)
        ↓
3.  Edit values-dev.yaml ONLY — add the specific key(s) that need fixing
        ↓
4.  git push
        ↓
5.  ArgoCD auto-reconciles  (or: kubectl apply -f app-of-apps.yaml)
```

**Never edit the chart library** (`cluster-nodes/` or `helm-templates/`) for
environment-specific concerns. That is what `values-dev.yaml` is for.

---

## How value overrides work

Helm **deep-merges maps recursively**. You only write the keys you want to change;
everything else keeps its default from `cluster-nodes/<app>/values.yaml`.

### Changing a single deeply-nested key

```yaml
# values-dev.yaml — fix the namespace after a first failed apply
global:
  namespace: my-actual-namespace   # only this key changes
```

```yaml
# values-dev.yaml — enable one exporter, change only its endpoint
otelCollector:
  exporters:
    victoriametricsExternal:
      enabled: true                  # only this key changes
      endpoint: "https://vm.corp.internal/api/v1/write"
      # auth.bearerTokenSecretRef keeps its default ("vm-external-auth")
      # all other otelCollector values are untouched
```

```yaml
# values-dev.yaml — reduce resource limits for the whole env
resources:
  limits:
    cpu: "250m"    # only cpu changes; memory.limits keeps its default
```

### ⚠️ Arrays are replaced, not merged

If you override a list value, write the **complete desired list**:

```yaml
# WRONG — drops all existing extraPorts, leaving only this one
service:
  extraPorts:
    - name: my-port
      port: 9999
      targetPort: 9999

# CORRECT — repeat existing entries plus your addition
service:
  extraPorts:
    - name: native       # existing port from app chart defaults
      port: 9000
      targetPort: 9000
    - name: my-port      # your new port
      port: 9999
      targetPort: 9999
```

Arrays that commonly require this treatment: `service.extraPorts`,
`ingress.hosts`, `ingress.tls`, `tolerations`, `volumes`, `volumeMounts`,
`envFrom`, `otelCollector.pipelines.*.receivers`.

---

## Values hierarchy

| Tier | File | Precedence |
|------|------|-----------|
| App defaults | `cluster-nodes/<app>/values.yaml` — auto-loaded by Helm | Base (lowest) |
| Env overrides | `values-<env>.yaml` — applied via ArgoCD `valueFiles` | Highest |

`helm-templates/common/values.yaml` is the **canonical field reference** — it
documents every supported key and its default. Consult it when writing overrides.

---

## Dependency setup

Each app chart depends on the `common` library. Run once per chart (or after
updating any `Chart.yaml`):

```bash
for app in grafana clickhouse victoriametrics tempo otel-collector; do
  helm dependency update cluster-nodes/$app
done
```

Commit the generated `Chart.lock` files. The `cluster-nodes/*/charts/` tarballs
are gitignored and regenerated locally by Helm.

---

## Single-click install

### Prerequisites

1. ArgoCD ≥ 2.6 installed (multi-source support required).
2. ArgoCD project named `observability` (or edit `spec.project`).
3. `CHARTS_REPO_URL` and `VALUES_REPO_URL` replaced in `app-of-apps.yaml`.
4. Target namespace:
   ```bash
   kubectl create namespace observability-dev
   ```
5. Required Secrets pre-created (see [Secrets](#secrets-reference)).
6. Dependencies resolved: `helm dependency update cluster-nodes/<app>`.

### Apply

```bash
kubectl apply -f app-of-apps.yaml   # from your cluster-configs repo
```

---

## Adding a new environment

1. Copy `values-dev.yaml` → `values-<env>.yaml`, adjust as needed.
2. Copy `cluster-configs/dev/app-of-apps.yaml`, update:
   - `metadata.name` suffixes (e.g. `grafana-staging`)
   - `environment` labels
   - `valueFiles` path (`$values/values-<env>.yaml`)
   - `destination.namespace`
3. Pre-create Secrets in the new namespace.
4. Apply.

---

## Enabling / disabling OTel exporters

Set `enabled: true/false` on any exporter in your `values-<env>.yaml`.
The OTel collector config is auto-generated from those flags — you never edit
a raw OTel YAML file.

### Auto-derived pipeline mapping

| Pipeline | Auto-populated from enabled exporters |
|----------|--------------------------------------|
| `metrics` | victoriametrics, victoriametricsExternal, awsCloudwatch, awsAMP, otlpGrpc |
| `traces` | tempo, otlpGrpc |
| `logs` | clickhouse, awsCloudwatch, otlpGrpc |

Override pipelines manually if needed:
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
Secrets in the target namespace before deploying.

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

AWS AMP auth uses IRSA — annotate the otel-collector ServiceAccount in your
`values-prod.yaml`:
```yaml
serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: arn:aws:iam::ACCOUNT_ID:role/amp-write-role
```

---

## Linting

```bash
helm dependency update cluster-nodes/grafana

helm lint cluster-nodes/grafana \
  -f cluster-configs/overrides/values-dev.yaml

helm lint cluster-nodes/otel-collector \
  -f cluster-configs/overrides/values-prod.yaml

# Dry-run template render
helm template grafana cluster-nodes/grafana \
  -f cluster-configs/overrides/values-dev.yaml
```

---

## Extending the library

### Add a field to all apps

1. Add the field + default + comment to `helm-templates/common/values.yaml`.
2. Reference it in the relevant `_*.tpl` template.
3. Override it in any app's `cluster-nodes/<app>/values.yaml` if the default
   is wrong for that app.

### Add a new OTel exporter

1. Add an entry under `otelCollector.exporters` in both
   `helm-templates/common/values.yaml` and `cluster-nodes/otel-collector/values.yaml`.
2. Add its config stanza to `common.otelExportersBlock` in
   `helm-templates/common/templates/_helpers.tpl`.
3. Add it to `common.otelPipelineExporters` auto-derivation logic.
4. Enable it per environment in `values-<env>.yaml`.

### Add a new app chart

```bash
mkdir -p cluster-nodes/myapp/templates
# Create Chart.yaml with common as dependency, values.yaml with app config,
# and thin template wrappers (copy from cluster-nodes/grafana/templates/)
helm dependency update cluster-nodes/myapp
```
