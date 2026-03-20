{{/*
Renders a ConfigMap for any observability stack app.
For generic apps, emits configMap.data as-is.
For otel-collector (otelCollector.enabled: true), auto-generates the full
OTel collector config from the otelCollector values block.

Call from an app chart's templates/configmap.yaml:
  {{- include "common.configmap" . }}
*/}}
{{- define "common.configmap" -}}
{{- if or .Values.configMap.enabled .Values.otelCollector.enabled }}
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "common.fullname" . }}
  namespace: {{ include "common.namespace" . }}
  labels:
    {{- include "common.labels" . | nindent 4 }}
data:
  {{- if .Values.otelCollector.enabled }}
  config.yaml: |
    {{- include "common.otelCollectorConfig" . | nindent 4 }}
  {{- else }}
  {{- toYaml .Values.configMap.data | nindent 2 }}
  {{- end }}
{{- end }}
{{- end }}
