{{- define "mcp-common.hpa" -}}
{{- $hpa := .Values.autoscaling | default dict }}
{{- if $hpa.enabled }}
{{- if include "mcp-common.sticky" . }}
{{- fail "autoscaling needs a stateless server: with server.transport sse or server.stateful true, scaling in ends every session in the removed pod" }}
{{- end }}
{{- /* A null bound takes the default of values.yaml; pdb.yaml counts the same minimum. */}}
{{- $min := int ($hpa.minReplicas | default 1) }}
{{- $max := int ($hpa.maxReplicas | default 3) }}
{{- if lt $max $min }}
{{- fail "autoscaling.maxReplicas must not be below autoscaling.minReplicas" }}
{{- end }}
{{- $targets := list
  (dict "title" "CPU" "resource" "cpu" "percentage" (int $hpa.targetCPUUtilizationPercentage))
  (dict "title" "Memory" "resource" "memory" "percentage" (int $hpa.targetMemoryUtilizationPercentage)) }}
{{- /* Utilization adds up the server, the extra containers and the native sidecars; plain init containers have exited. */}}
{{- $containers := list (dict "where" "" "resources" .Values.resources) }}
{{- range .Values.extraContainers }}
{{- $containers = append $containers (dict "where" (printf " in extraContainers %q" .name) "resources" .resources) }}
{{- end }}
{{- range .Values.initContainers }}
{{- if eq (toString .restartPolicy) "Always" }}
{{- $containers = append $containers (dict "where" (printf " in initContainers %q" .name) "resources" .resources) }}
{{- end }}
{{- end }}
{{- $metrics := list }}
{{- range $target := $targets }}
{{- if $target.percentage }}
{{- range $containers }}
{{- $resources := .resources | default dict }}
{{- $request := index ($resources.requests | default dict) $target.resource }}
{{- /* Kubernetes copies a limit into a missing request. */}}
{{- $limit := index ($resources.limits | default dict) $target.resource }}
{{- if and (kindIs "invalid" $request) (kindIs "invalid" $limit) }}
{{- fail (printf "autoscaling.target%sUtilizationPercentage needs resources.requests.%s%s: utilization is a share of the request" $target.title $target.resource .where) }}
{{- end }}
{{- end }}
{{- $metric := dict "name" $target.resource "target" (dict "type" "Utilization" "averageUtilization" $target.percentage) }}
{{- $metrics = append $metrics (dict "type" "Resource" "resource" $metric) }}
{{- end }}
{{- end }}
{{- if not $metrics }}
{{- fail "autoscaling needs a target: set targetCPUUtilizationPercentage or targetMemoryUtilizationPercentage" }}
{{- end }}
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: {{ include "mcp-common.fullname" . | quote }}
  labels:
    {{- include "mcp-common.labels" . | nindent 4 }}
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: Deployment
    name: {{ include "mcp-common.fullname" . | quote }}
  minReplicas: {{ $min }}
  maxReplicas: {{ $max }}
  metrics:
    {{- toYaml $metrics | nindent 4 }}
  {{- with $hpa.behavior }}
  behavior:
    {{- toYaml . | nindent 4 }}
  {{- end }}
{{- end }}
{{- end }}
