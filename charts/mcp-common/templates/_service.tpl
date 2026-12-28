{{- define "mcp-common.service" -}}
{{- if and .Values.service.loadBalancerSourceRanges (ne .Values.service.type "LoadBalancer") }}
{{- fail "service.loadBalancerSourceRanges needs service.type LoadBalancer: Kubernetes rejects it on any other type" }}
{{- end }}
{{- if and (gt (int .Values.service.nodePort) 0) (eq .Values.service.type "ClusterIP") }}
{{- fail "service.nodePort needs service.type NodePort or LoadBalancer" }}
{{- end }}
{{- if and .Values.service.externalTrafficPolicy (eq .Values.service.type "ClusterIP") }}
{{- fail "service.externalTrafficPolicy needs service.type NodePort or LoadBalancer" }}
{{- end }}
{{- if and .Values.service.loadBalancerClass (ne .Values.service.type "LoadBalancer") }}
{{- fail "service.loadBalancerClass needs service.type LoadBalancer" }}
{{- end }}
apiVersion: v1
kind: Service
metadata:
  name: {{ include "mcp-common.fullname" . | quote }}
  labels:
    {{- /* service.labels wins over commonLabels; a key the chart sets fails in either. */}}
    {{- $own := include "mcp-common.labels" (dict "Chart" .Chart "Release" .Release "Values" (omit .Values "commonLabels")) }}
    {{- $own | nindent 4 }}
    {{- with include "mcp-common.commonLabels" (dict "labels" .Values.commonLabels "except" .Values.service.labels) | trim }}
    {{- . | nindent 4 }}
    {{- end }}
    {{- $chartLabels := fromYaml $own }}
    {{- range $key, $value := .Values.service.labels }}
    {{- if hasKey $chartLabels $key }}
    {{- fail (printf "service.labels: %q is set by the chart" $key) }}
    {{- end }}
    {{- dict $key $value | toYaml | nindent 4 }}
    {{- end }}
  {{- with .Values.service.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  type: {{ .Values.service.type }}
  {{- with .Values.service.loadBalancerClass }}
  loadBalancerClass: {{ . | quote }}
  {{- end }}
  {{- with .Values.service.loadBalancerSourceRanges }}
  loadBalancerSourceRanges:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Values.service.internalTrafficPolicy }}
  internalTrafficPolicy: {{ . }}
  {{- end }}
  {{- with .Values.service.externalTrafficPolicy }}
  externalTrafficPolicy: {{ . }}
  {{- end }}
  {{- with .Values.service.trafficDistribution }}
  trafficDistribution: {{ . | quote }}
  {{- end }}
  {{- with .Values.service.sessionAffinity }}
  sessionAffinity: {{ . }}
  {{- /* Only supergateway's stateful sessions have a timeout to follow. */}}
  {{- if and (eq . "ClientIP") (include "mcp-common.sticky" $) (not (include "mcp-common.sse" $)) }}
  {{- $seconds := div (add (int64 $.Values.server.sessionTimeout) 999) 1000 | min 86400 }}
  {{- /* 10800 is the Kubernetes default and 86400 the most it accepts. */}}
  {{- if gt $seconds 10800 }}
  sessionAffinityConfig:
    clientIP:
      timeoutSeconds: {{ $seconds }}
  {{- end }}
  {{- end }}
  {{- end }}
  ports:
    - port: {{ .Values.service.port }}
      targetPort: http
      protocol: TCP
      name: http
      {{- if gt (int .Values.service.nodePort) 0 }}
      nodePort: {{ int .Values.service.nodePort }}
      {{- end }}
      {{- with .Values.service.appProtocol }}
      appProtocol: {{ . | quote }}
      {{- end }}
    {{- range .Values.extraPorts }}
    - port: {{ .servicePort | default .containerPort }}
      targetPort: {{ .name | quote }}
      protocol: TCP
      name: {{ .name | quote }}
    {{- end }}
  selector:
    {{- include "mcp-common.selectorLabels" . | nindent 4 }}
{{- end }}
