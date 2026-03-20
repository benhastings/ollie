{{/*
_helpers.tpl — Shared template helpers for the common observability chart.

All define blocks are prefixed "common." to avoid collisions when this chart
is used as a dependency.
*/}}

{{/*
Expand the name of the chart.
*/}}
{{- define "common.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a fully-qualified release name, capped at 63 characters.
The Kubernetes DNS spec mandates names ≤ 63 characters.
*/}}
{{- define "common.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create the chart label value: <name>-<version> with '+' replaced by '_'.
*/}}
{{- define "common.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels — applied to every resource.
Includes selector labels plus chart metadata and any global.labels overrides.
*/}}
{{- define "common.labels" -}}
helm.sh/chart: {{ include "common.chart" . }}
{{ include "common.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- with .Values.global.labels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
Selector labels — used by Service selectors and Deployment matchLabels.
Must remain stable across upgrades (do NOT include chart version here).
*/}}
{{- define "common.selectorLabels" -}}
app.kubernetes.io/name: {{ include "common.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Resolve the ServiceAccount name for this release.
*/}}
{{- define "common.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "common.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Resolve the target namespace.
Prefer global.namespace; fall back to the release namespace.
*/}}
{{- define "common.namespace" -}}
{{- default .Release.Namespace .Values.global.namespace }}
{{- end }}

{{/* ============================================================
     OpenTelemetry Collector helpers
     ============================================================ */}}

{{/*
Render the full OTel collector config YAML.
Called from configmap.yaml when otelCollector.enabled is true.
*/}}
{{- define "common.otelCollectorConfig" -}}
receivers:
  {{- toYaml .Values.otelCollector.receivers | nindent 2 }}

processors:
  {{- toYaml .Values.otelCollector.processors | nindent 2 }}

exporters:
  {{- include "common.otelExportersBlock" . | nindent 2 }}

service:
  pipelines:
    metrics:
      receivers: {{ toYaml .Values.otelCollector.pipelines.metrics.receivers | nindent 8 | trim }}
      processors: {{ toYaml .Values.otelCollector.pipelines.metrics.processors | nindent 8 | trim }}
      exporters: {{ include "common.otelPipelineExporters" (dict "root" . "pipeline" "metrics") | nindent 8 | trim }}
    traces:
      receivers: {{ toYaml .Values.otelCollector.pipelines.traces.receivers | nindent 8 | trim }}
      processors: {{ toYaml .Values.otelCollector.pipelines.traces.processors | nindent 8 | trim }}
      exporters: {{ include "common.otelPipelineExporters" (dict "root" . "pipeline" "traces") | nindent 8 | trim }}
    logs:
      receivers: {{ toYaml .Values.otelCollector.pipelines.logs.receivers | nindent 8 | trim }}
      processors: {{ toYaml .Values.otelCollector.pipelines.logs.processors | nindent 8 | trim }}
      exporters: {{ include "common.otelPipelineExporters" (dict "root" . "pipeline" "logs") | nindent 8 | trim }}
{{- end }}

{{/*
Render the exporters block of the OTel config — only includes enabled exporters.
Each enabled exporter emits its config stanza.
*/}}
{{- define "common.otelExportersBlock" -}}
{{- $exp := .Values.otelCollector.exporters }}

{{- if $exp.victoriametrics.enabled }}
prometheusremotewrite/victoriametrics:
  endpoint: {{ $exp.victoriametrics.endpoint | quote }}
  tls:
    insecure: true
{{- end }}

{{- if $exp.victoriametricsExternal.enabled }}
prometheusremotewrite/victoriametricsExternal:
  endpoint: {{ $exp.victoriametricsExternal.endpoint | quote }}
  {{- if $exp.victoriametricsExternal.auth.bearerTokenSecretRef }}
  headers:
    Authorization: "${VICTORIAMETRICS_EXTERNAL_TOKEN}"
  {{- end }}
  tls:
    insecure: false
{{- end }}

{{- if $exp.awsCloudwatch.enabled }}
awscloudwatch:
  region: {{ $exp.awsCloudwatch.region | quote }}
  namespace: {{ $exp.awsCloudwatch.namespace | quote }}
  log_group_name: {{ $exp.awsCloudwatch.log_group_name | quote }}
  log_stream_name: {{ $exp.awsCloudwatch.log_stream_name | quote }}
{{- end }}

{{- if $exp.awsAMP.enabled }}
prometheusremotewrite/awsamp:
  endpoint: {{ $exp.awsAMP.endpoint | quote }}
  auth:
    authenticator: sigv4auth
  tls:
    insecure: false
extensions:
  sigv4auth:
    region: {{ $exp.awsAMP.region | quote }}
    service: "aps"
{{- end }}

{{- if $exp.otlpGrpc.enabled }}
otlp/grpc:
  endpoint: {{ $exp.otlpGrpc.endpoint | quote }}
  tls:
    insecure: {{ $exp.otlpGrpc.tls.insecure }}
  {{- if $exp.otlpGrpc.authSecretRef }}
  headers:
    Authorization: "${OTLP_GRPC_AUTH_TOKEN}"
  {{- end }}
{{- end }}

{{- if $exp.tempo.enabled }}
otlp/tempo:
  endpoint: {{ $exp.tempo.endpoint | quote }}
  tls:
    insecure: {{ $exp.tempo.tls.insecure }}
{{- end }}

{{- if $exp.clickhouse.enabled }}
clickhouse:
  endpoint: {{ $exp.clickhouse.endpoint | quote }}
  database: {{ $exp.clickhouse.database | quote }}
  logs_table_name: {{ $exp.clickhouse.logs_table_name | quote }}
  {{- if $exp.clickhouse.authSecretRef }}
  username: "${CLICKHOUSE_USERNAME}"
  password: "${CLICKHOUSE_PASSWORD}"
  {{- end }}
{{- end }}
{{- end }}

{{/*
Resolve the exporters list for a given pipeline.

Args (passed as dict):
  root     — the top-level template context (.)
  pipeline — one of: metrics | traces | logs

If the pipeline's exporters list is non-empty, use it verbatim (manual override).
Otherwise auto-derive from enabled exporters.

Auto-derivation mapping:
  metrics : victoriametrics, victoriametricsExternal, awsCloudwatch, awsAMP, otlpGrpc
  traces  : tempo, otlpGrpc
  logs    : clickhouse, awsCloudwatch, otlpGrpc
*/}}
{{- define "common.otelPipelineExporters" -}}
{{- $root := .root }}
{{- $pipeline := .pipeline }}
{{- $exp := $root.Values.otelCollector.exporters }}

{{- /* Retrieve the configured exporters list for this pipeline */}}
{{- $configured := list }}
{{- if eq $pipeline "metrics" }}
{{- $configured = $root.Values.otelCollector.pipelines.metrics.exporters }}
{{- else if eq $pipeline "traces" }}
{{- $configured = $root.Values.otelCollector.pipelines.traces.exporters }}
{{- else if eq $pipeline "logs" }}
{{- $configured = $root.Values.otelCollector.pipelines.logs.exporters }}
{{- end }}

{{- /* If explicitly provided, use as-is */}}
{{- if $configured }}
{{- toYaml $configured }}
{{- else }}
{{- /* Auto-derive */}}
{{- $derived := list }}
{{- if eq $pipeline "metrics" }}
  {{- if $exp.victoriametrics.enabled }}
    {{- $derived = append $derived "prometheusremotewrite/victoriametrics" }}
  {{- end }}
  {{- if $exp.victoriametricsExternal.enabled }}
    {{- $derived = append $derived "prometheusremotewrite/victoriametricsExternal" }}
  {{- end }}
  {{- if $exp.awsCloudwatch.enabled }}
    {{- $derived = append $derived "awscloudwatch" }}
  {{- end }}
  {{- if $exp.awsAMP.enabled }}
    {{- $derived = append $derived "prometheusremotewrite/awsamp" }}
  {{- end }}
  {{- if $exp.otlpGrpc.enabled }}
    {{- $derived = append $derived "otlp/grpc" }}
  {{- end }}
{{- else if eq $pipeline "traces" }}
  {{- if $exp.tempo.enabled }}
    {{- $derived = append $derived "otlp/tempo" }}
  {{- end }}
  {{- if $exp.otlpGrpc.enabled }}
    {{- $derived = append $derived "otlp/grpc" }}
  {{- end }}
{{- else if eq $pipeline "logs" }}
  {{- if $exp.clickhouse.enabled }}
    {{- $derived = append $derived "clickhouse" }}
  {{- end }}
  {{- if $exp.awsCloudwatch.enabled }}
    {{- $derived = append $derived "awscloudwatch" }}
  {{- end }}
  {{- if $exp.otlpGrpc.enabled }}
    {{- $derived = append $derived "otlp/grpc" }}
  {{- end }}
{{- end }}
{{- toYaml $derived }}
{{- end }}
{{- end }}
