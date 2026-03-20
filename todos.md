# Observability Stack Helm Chart — Claude Code Todos

## Goal

Build a production-grade, multi-environment Helm chart suite that packages the following applications into a single cohesive observability stack:

- **Grafana** — dashboards and visualization
- **ClickHouse** — long-term log/event storage
- **VictoriaMetrics** — metrics storage and query
- **Tempo** — distributed tracing backend
- **OpenTelemetry Collector (otel-collector)** — telemetry ingestion and routing

---

## Repository Structure

Scaffold the following directory layout:

```
.
├── cluster-configs/
│   ├── <env-name>/               # One directory per environment (e.g. dev, staging, prod)
│   │   ├── app-of-apps.yaml      # ArgoCD App-of-Apps manifest for single-click install
│   │   └── values-override.yaml  # Environment-level value overrides
│   └── ...
│
├── cluster-nodes/
│   ├── grafana/
│   │   └── values.yaml           # App-specific overrides only — minimal, no templates
│   ├── clickhouse/
│   │   └── values.yaml
│   ├── victoriametrics/
│   │   └── values.yaml
│   ├── tempo/
│   │   └── values.yaml
│   └── otel-collector/
│       └── values.yaml
│
└── helm-templates/
    └── common/
        ├── Chart.yaml
        ├── values.yaml            # Full default values — this is the source of truth
        └── templates/
            ├── deployment.yaml    # Templated, reusable across all apps
            ├── service.yaml
            ├── configmap.yaml
            ├── serviceaccount.yaml
            ├── ingress.yaml
            └── _helpers.tpl       # Shared template helpers
```

---

## Architecture Principles

### Common Chart Pattern

The `helm-templates/common` chart is the backbone. All five applications consume it. The design goals are:

- Each app in `cluster-nodes/<app>/values.yaml` should contain **only** the values that differ from the common defaults
- No application should have its own `templates/` directory — all templating lives in `common`
- The common chart's `values.yaml` must be extensively documented with every supported field, sensible defaults, and clear comments explaining what each value does
- Use Helm library chart pattern (`type: library` in Chart.yaml) or a wrapper chart pattern — choose whichever allows cleanest per-app consumption with ArgoCD

### Values Hierarchy (low to high precedence)

1. `helm-templates/common/values.yaml` — all defaults
2. `cluster-nodes/<app>/values.yaml` — app-specific overrides
3. `cluster-configs/<env>/values-override.yaml` — environment-level overrides

ArgoCD Application manifests in `cluster-configs/<env>/` should wire these together using `valueFiles`.

---

## OpenTelemetry Collector — Multi-Destination Routing

This is the most critical configuration surface. The otel-collector must support:

- **Multiple simultaneous exporters** — e.g. send metrics to internal VictoriaMetrics AND an external endpoint at the same time
- **Conditional exporter activation per environment** — some envs send to AWS CloudWatch, some to a third-party VictoriaMetrics, some to both
- **Pipeline composition via values** — the `receivers`, `processors`, `exporters`, and `service.pipelines` blocks in the OTel config should all be drivable from Helm values, not hardcoded in templates

### Required exporter targets to support (configurable, not all required per env):

- Internal VictoriaMetrics (remoteWrite)
- External/third-party VictoriaMetrics (remoteWrite to external URL)
- AWS CloudWatch or AWS AMP (Amazon Managed Prometheus)
- Generic OTLP gRPC/HTTP endpoints (for arbitrary downstream collectors or vendors)
- Tempo (traces)
- ClickHouse (logs via clickhouse exporter or loki-compatible endpoint)

### Values design for otel-collector:

Model the `otel-collector` values to allow something like:

```yaml
otelCollector:
  exporters:
    victoriametrics:
      enabled: true
      endpoint: http://victoriametrics:8428/api/v1/write
    victoriametricsExternal:
      enabled: false
      endpoint: https://external-vm.example.com/api/v1/write
      auth:
        bearerToken: ""
    awsCloudwatch:
      enabled: false
      region: us-east-1
      namespace: my-service
    awsAMP:
      enabled: false
      endpoint: ""
      region: us-east-1
    otlpGrpc:
      enabled: false
      endpoint: ""
    tempo:
      enabled: true
      endpoint: http://tempo:4317
    clickhouse:
      enabled: true
      endpoint: http://clickhouse:8123
  pipelines:
    metrics:
      exporters: []  # auto-populated from enabled exporters, or manually overridden
    traces:
      exporters: []
    logs:
      exporters: []
```

The template should **auto-derive** the active exporters and pipeline config from `enabled: true` flags, while still allowing manual override of the full pipeline definition if needed.

---

## ArgoCD Integration

### App-of-Apps

Each `cluster-configs/<env>/app-of-apps.yaml` should be a single ArgoCD `Application` resource that points to a directory of child `Application` manifests — one per stack component.

Each child `Application` should:
- Reference the common chart as its Helm source
- Layer in `cluster-nodes/<app>/values.yaml` and `cluster-configs/<env>/values-override.yaml` via `valueFiles`
- Use a consistent project, destination namespace, and sync policy (automated with self-heal)

### Single-click install

The intent is: apply `app-of-apps.yaml` to a cluster and the entire observability stack reconciles automatically. Document this in a `README.md` at the repo root.

---

## Deliverables Checklist

- [ ] Full directory scaffold with all files stubbed out
- [ ] `helm-templates/common/Chart.yaml` with `type: library` or wrapper pattern
- [ ] `helm-templates/common/values.yaml` — complete with all configurable fields, grouped by app, with inline documentation
- [ ] `helm-templates/common/templates/` — all reusable templates using `{{ .Values.<app> }}` scoping
- [ ] `helm-templates/common/templates/_helpers.tpl` — name helpers, label helpers, selector helpers
- [ ] `cluster-nodes/<app>/values.yaml` for all five apps — minimal, only app-specific diffs
- [ ] `cluster-configs/dev/` and `cluster-configs/prod/` as example environments
- [ ] `cluster-configs/<env>/app-of-apps.yaml` — valid ArgoCD App-of-Apps manifests
- [ ] OTel collector config template that auto-builds pipelines from enabled exporters
- [ ] `README.md` — explains the architecture, values hierarchy, how to add a new environment, and how to enable/disable exporters
- [ ] All YAML must be valid and lintable with `helm lint`

---

## Constraints and Notes

- **No hardcoded namespaces** — all namespaces must be values-driven
- **No app should have its own templates directory** — everything goes through common
- **Keep cluster-nodes values minimal** — if a value is already correct in common defaults, do not repeat it in the app override
- **Auth/secrets** — use `secretRef` patterns where credentials are needed (bearer tokens, passwords); do not put secrets inline in values files; document what secrets must be pre-created
- **Resource requests/limits** — provide sensible defaults in common values, overridable per app and per environment
- **Helm chart API version** — use `apiVersion: v2`
- **ArgoCD API version** — use `argoproj.io/v1alpha1`
