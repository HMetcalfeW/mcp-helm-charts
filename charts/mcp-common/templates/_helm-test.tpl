{{- define "mcp-common.helm-test" -}}
{{- /* Not under templates/tests/: .helmignore's tests/ would leave it out of the package. */}}
{{- $test := .Values.helmTest | default dict }}
{{- if and $test.enabled (not (include "mcp-common.sse" .)) }}
apiVersion: v1
kind: Pod
metadata:
  name: {{ include "mcp-common.fullname" . }}-test
  labels:
    helm.sh/chart: {{ include "mcp-common.chart" . }}
    {{- include "mcp-common.testSelectorLabels" . | nindent 4 }}
    app.kubernetes.io/managed-by: {{ .Release.Service }}
    {{- with include "mcp-common.commonLabels" (dict "labels" .Values.commonLabels) | trim }}
    {{- . | nindent 4 }}
    {{- end }}
  annotations:
    helm.sh/hook: test
    helm.sh/hook-delete-policy: before-hook-creation
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  enableServiceLinks: false
  {{- with include "mcp-common.imagePullSecrets" . }}
  imagePullSecrets:
    {{- . | nindent 4 }}
  {{- end }}
  {{- with .Values.runtimeClassName }}
  runtimeClassName: {{ . | quote }}
  {{- end }}
  securityContext:
    runAsNonRoot: true
    runAsUser: 10001
    runAsGroup: 10001
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: mcp-check
      image: "{{ include "mcp-common.image" (dict "image" $test.image "global" .Values.global) }}"
      imagePullPolicy: {{ .Values.image.pullPolicy }}
      command:
        - node
        - -e
        - {{ .Files.Get "files/mcp-check.js" | toJson }}
      env:
        - name: MCP_URL
          value: "http://{{ include "mcp-common.fullname" . }}:{{ .Values.service.port }}{{ include "mcp-common.path" . }}"
        - name: MCP_EXPECT
          value: {{ $test.expect | default "tools" | quote }}
      resources:
        requests:
          cpu: 10m
          memory: 64Mi
        limits:
          memory: 128Mi
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop:
            - ALL
        seccompProfile:
          type: RuntimeDefault
  {{- with .Values.nodeSelector }}
  nodeSelector:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Values.tolerations }}
  tolerations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
{{- end }}
{{- end }}
