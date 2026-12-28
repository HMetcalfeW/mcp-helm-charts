{{- define "mcp-common.configmap-files" -}}
{{- if (.Values.config).files }}
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "mcp-common.fullname" . }}-files
  labels:
    {{- include "mcp-common.labels" . | nindent 4 }}
data:
  {{- range $name, $content := .Values.config.files }}
  {{ $name | quote }}: {{ $content | quote }}
  {{- end }}
{{- end }}
{{- end }}
