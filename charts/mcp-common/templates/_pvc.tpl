{{- define "mcp-common.pvc" -}}
{{- $persistence := .Values.persistence | default dict }}
{{- if and $persistence.enabled (not $persistence.existingClaim) }}
{{- $annotations := dict "helm.sh/resource-policy" "keep" }}
{{- range $key, $value := $persistence.annotations }}
{{- $_ := set $annotations $key $value }}
{{- end }}
{{- /* helm uninstall leaves an object behind for any value here, so turning keeping off means no key. */}}
{{- if not (get $annotations "helm.sh/resource-policy") }}
{{- $_ := unset $annotations "helm.sh/resource-policy" }}
{{- end }}
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: {{ include "mcp-common.fullname" . }}-data
  labels:
    {{- include "mcp-common.labels" . | nindent 4 }}
  {{- with $annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  accessModes:
    {{- toYaml ($persistence.accessModes | default (list "ReadWriteOnce")) | nindent 4 }}
  {{- with $persistence.storageClass }}
  storageClassName: {{ . | quote }}
  {{- end }}
  resources:
    requests:
      storage: {{ $persistence.size | default "1Gi" | quote }}
{{- end }}
{{- end }}
