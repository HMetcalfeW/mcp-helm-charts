{{- define "mcp-common.networkpolicy" -}}
{{- $policy := .Values.networkPolicy | default dict }}
{{- if $policy.enabled }}
{{- /* The test pod exists only when helm-test.yaml renders it. */}}
{{- $test := and (.Values.helmTest | default dict).enabled (not (include "mcp-common.sse" .)) }}
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: {{ include "mcp-common.fullname" . | quote }}
  labels:
    {{- include "mcp-common.labels" . | nindent 4 }}
spec:
  podSelector:
    matchLabels:
      {{- include "mcp-common.selectorLabels" . | nindent 6 }}
  policyTypes:
    - Ingress
    {{- if $policy.egress }}
    - Egress
    {{- end }}
  {{- /* A rule with an empty "from" admits everyone, so no peers means no rule. */}}
  {{- if or $policy.allowFrom $test }}
  ingress:
    {{- with $policy.allowFrom }}
    - from:
        {{- toYaml . | nindent 8 }}
      ports:
        - port: {{ $.Values.server.port }}
          protocol: TCP
        {{- range $.Values.extraPorts }}
        - port: {{ .containerPort }}
          protocol: TCP
        {{- end }}
    {{- end }}
    {{- if $test }}
    - from:
        - podSelector:
            matchLabels:
              {{- include "mcp-common.testSelectorLabels" . | nindent 14 }}
      ports:
        - port: {{ .Values.server.port }}
          protocol: TCP
    {{- end }}
  {{- end }}
  {{- with $policy.egress }}
  egress:
    {{- toYaml . | nindent 4 }}
  {{- end }}
{{- end }}
{{- end }}
