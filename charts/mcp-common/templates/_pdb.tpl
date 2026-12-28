{{- define "mcp-common.pdb" -}}
{{- $pdb := .Values.podDisruptionBudget | default dict }}
{{- if $pdb.enabled }}
{{- $min := $pdb.minAvailable }}
{{- $max := $pdb.maxUnavailable }}
{{- /* Not "default" or "with": 0 is a set value, and only an empty string is unset. */}}
{{- $hasMin := and (not (kindIs "invalid" $min)) (ne (toString $min) "") }}
{{- $hasMax := and (not (kindIs "invalid" $max)) (ne (toString $max) "") }}
{{- if and $hasMin $hasMax }}
{{- fail "podDisruptionBudget: set minAvailable or maxUnavailable, not both" }}
{{- end }}
{{- $replicas := .Values.replicaCount }}
{{- if (.Values.autoscaling | default dict).enabled }}
{{- $replicas = .Values.autoscaling.minReplicas | default 1 }}
{{- end }}
{{- /* maxUnavailable 0 and minAvailable "100%" block drains at any replica count, so they stay the user's choice. */}}
{{- if $hasMin }}
{{- $needed := 0 }}
{{- if not (kindIs "string" $min) }}
{{- $needed = int $min }}
{{- $min = $needed }}
{{- else if lt (atoi (trimSuffix "%" $min)) 100 }}
{{- /* Kubernetes rounds a minAvailable percentage up. */}}
{{- $needed = div (add (mul (atoi (trimSuffix "%" $min)) (int $replicas)) 99) 100 }}
{{- end }}
{{- /* At 0 replicas there is no pod for a drain to wait on. */}}
{{- if and (gt (int $replicas) 0) (ge (int $needed) (int $replicas)) }}
{{- fail (printf "podDisruptionBudget.minAvailable %v leaves no pod to evict out of %d, so a node drain would never finish: lower it or use maxUnavailable" $min (int $replicas)) }}
{{- end }}
{{- end }}
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ include "mcp-common.fullname" . | quote }}
  labels:
    {{- include "mcp-common.labels" . | nindent 4 }}
spec:
  {{- if $hasMin }}
  minAvailable: {{ toJson $min }}
  {{- else }}
  maxUnavailable: {{ if $hasMax }}{{ toJson $max }}{{ else }}1{{ end }}
  {{- end }}
  {{- with $pdb.unhealthyPodEvictionPolicy }}
  unhealthyPodEvictionPolicy: {{ . }}
  {{- end }}
  selector:
    matchLabels:
      {{- include "mcp-common.selectorLabels" . | nindent 6 }}
{{- end }}
{{- end }}
