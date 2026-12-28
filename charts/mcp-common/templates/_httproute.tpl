{{- define "mcp-common.httproute" -}}
{{- $route := .Values.httpRoute | default dict }}
{{- if $route.enabled }}
{{- if not $route.parentRefs }}
{{- fail "httpRoute.enabled needs httpRoute.parentRefs: name the Gateway the route attaches to" }}
{{- end }}
{{- if and (include "mcp-common.sticky" .) (gt (int .Values.replicaCount) 1) }}
{{- fail "httpRoute with replicaCount above 1 needs a stateless server: a Gateway picks the pod itself, so service.sessionAffinity does not apply" }}
{{- end }}
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: {{ include "mcp-common.fullname" . | quote }}
  labels:
    {{- /* httpRoute.labels wins over commonLabels; a key the chart sets fails in either. */}}
    {{- $own := include "mcp-common.labels" (dict "Chart" .Chart "Release" .Release "Values" (omit .Values "commonLabels")) }}
    {{- $own | nindent 4 }}
    {{- with include "mcp-common.commonLabels" (dict "labels" .Values.commonLabels "except" $route.labels) | trim }}
    {{- . | nindent 4 }}
    {{- end }}
    {{- $chartLabels := fromYaml $own }}
    {{- range $key, $value := $route.labels }}
    {{- if hasKey $chartLabels $key }}
    {{- fail (printf "httpRoute.labels: %q is set by the chart" $key) }}
    {{- end }}
    {{- dict $key $value | toYaml | nindent 4 }}
    {{- end }}
  {{- with $route.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  parentRefs:
    {{- toYaml $route.parentRefs | nindent 4 }}
  {{- with $route.hostnames }}
  hostnames:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  rules:
    - backendRefs:
        - name: {{ include "mcp-common.fullname" . | quote }}
          port: {{ .Values.service.port }}
      {{- /* No matches means PathPrefix /: SSE posts to a second path, and some servers serve several. */}}
      {{- with $route.matches }}
      matches:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $route.filters }}
      filters:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $route.timeouts }}
      timeouts:
        {{- toYaml . | nindent 8 }}
      {{- end }}
{{- end }}
{{- end }}
