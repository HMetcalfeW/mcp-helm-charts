{{- define "mcp-common.configmap" -}}
{{- if .Values.env }}
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "mcp-common.fullname" . }}-config
  labels:
    {{- include "mcp-common.labels" . | nindent 4 }}
data:
  {{- range $key, $value := .Values.env }}
  {{ $key | quote }}: {{ $value | quote }}
  {{- end }}
{{- end }}
{{- end }}
