{{/*
_helpers.tpl — Shared template helpers for the common observability chart.

When common is rendered as a subchart of an app chart (e.g. grafana),
.Release.Name is the app release name ("grafana"), so all resource names
and labels resolve correctly without needing a chart-name suffix.
*/}}

{{/*
App name — used in labels. Defaults to the release name.
Override with nameOverride in values.
*/}}
{{- define "common.name" -}}
{{- default .Release.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Fully-qualified resource name.
Uses .Release.Name directly so subchart resources are named "grafana",
not "grafana-common". Override with fullnameOverride if needed.
*/}}
{{- define "common.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{/*
Chart label value: <name>-<version>.
*/}}
{{- define "common.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels applied to every resource.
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
Selector labels — must be stable across upgrades (no chart version here).
*/}}
{{- define "common.selectorLabels" -}}
app.kubernetes.io/name: {{ include "common.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
ServiceAccount name for the release.
*/}}
{{- define "common.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "common.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Target namespace.
global.namespace flows from any values file to all subcharts automatically.
Falls back to the Helm release namespace if not set.
*/}}
{{- define "common.namespace" -}}
{{- coalesce .Values.global.namespace .Release.Namespace }}
{{- end }}

{{/* ============================================================
     OpenTelemetry Collector helpers
     Used by configmap.yaml when otelCollector.enabled is true.
     ============================================================ */}}

{{/*
Full OTel collector config document rendered into the ConfigMap.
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
Renders only the enabled exporters into the OTel exporters block.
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
Resolves the exporter list for a given pipeline.
If the pipeline's exporters list is non-empty, use it verbatim.
Otherwise auto-derive from enabled flags.

Auto-derivation:
  metrics : victoriametrics, victoriametricsExternal, awsCloudwatch, awsAMP, otlpGrpc
  traces  : tempo, otlpGrpc
  logs    : clickhouse, awsCloudwatch, otlpGrpc
*/}}
{{- define "common.otelPipelineExporters" -}}
{{- $root := .root }}
{{- $pipeline := .pipeline }}
{{- $exp := $root.Values.otelCollector.exporters }}

{{- $configured := list }}
{{- if eq $pipeline "metrics" }}
{{- $configured = $root.Values.otelCollector.pipelines.metrics.exporters }}
{{- else if eq $pipeline "traces" }}
{{- $configured = $root.Values.otelCollector.pipelines.traces.exporters }}
{{- else if eq $pipeline "logs" }}
{{- $configured = $root.Values.otelCollector.pipelines.logs.exporters }}
{{- end }}

{{- if $configured }}
{{- toYaml $configured }}
{{- else }}
{{- $derived := list }}
{{- if eq $pipeline "metrics" }}
  {{- if $exp.victoriametrics.enabled }}{{- $derived = append $derived "prometheusremotewrite/victoriametrics" }}{{- end }}
  {{- if $exp.victoriametricsExternal.enabled }}{{- $derived = append $derived "prometheusremotewrite/victoriametricsExternal" }}{{- end }}
  {{- if $exp.awsCloudwatch.enabled }}{{- $derived = append $derived "awscloudwatch" }}{{- end }}
  {{- if $exp.awsAMP.enabled }}{{- $derived = append $derived "prometheusremotewrite/awsamp" }}{{- end }}
  {{- if $exp.otlpGrpc.enabled }}{{- $derived = append $derived "otlp/grpc" }}{{- end }}
{{- else if eq $pipeline "traces" }}
  {{- if $exp.tempo.enabled }}{{- $derived = append $derived "otlp/tempo" }}{{- end }}
  {{- if $exp.otlpGrpc.enabled }}{{- $derived = append $derived "otlp/grpc" }}{{- end }}
{{- else if eq $pipeline "logs" }}
  {{- if $exp.clickhouse.enabled }}{{- $derived = append $derived "clickhouse" }}{{- end }}
  {{- if $exp.awsCloudwatch.enabled }}{{- $derived = append $derived "awscloudwatch" }}{{- end }}
  {{- if $exp.otlpGrpc.enabled }}{{- $derived = append $derived "otlp/grpc" }}{{- end }}
{{- end }}
{{- toYaml $derived }}
{{- end }}
{{- end }}
