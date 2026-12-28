{{- define "mcp-common.notes" -}}
{{ .Release.Name }} is installed ({{ .Values.mode }} mode{{ if eq .Values.mode "supergateway" }}: {{ .Values.command }}{{ end }}).

MCP endpoint, from inside the cluster:

    http://{{ include "mcp-common.fullname" . }}.{{ .Release.Namespace }}.svc.cluster.local:{{ .Values.service.port }}{{ include "mcp-common.path" . }}
{{- range .Values.extraPorts }}
    http://{{ include "mcp-common.fullname" $ }}.{{ $.Release.Namespace }}.svc.cluster.local:{{ .servicePort | default .containerPort }}  ({{ .name }}: the path is the server's own)
{{- end }}

From your machine:

    kubectl port-forward svc/{{ include "mcp-common.fullname" . }} {{ .Values.service.port }}:{{ .Values.service.port }} -n {{ .Release.Namespace }}
    # then connect to http://localhost:{{ .Values.service.port }}{{ include "mcp-common.path" . }}
{{- if and (.Values.httpRoute).enabled (.Values.httpRoute).hostnames }}

Through the HTTPRoute, with the scheme and port of the Gateway's listener:
{{ range .Values.httpRoute.hostnames }}
    {{ . }}{{ include "mcp-common.path" $ }}
{{- end }}
{{- end }}
{{- if and (.Values.helmTest | default dict).enabled (not (include "mcp-common.sse" .)) }}

Once the pod is Ready, check that it answers MCP requests:

    helm test {{ .Release.Name }} -n {{ .Release.Namespace }}
{{- end }}
{{- if include "mcp-common.sticky" . }}
{{- if eq (toString .Values.service.sessionAffinity) "ClientIP" }}

Connections and sessions live in each pod's memory, and ClientIP affinity keeps one client address on one
pod: clients behind one gateway share a pod, and traffic that skips the Service's cluster IP ignores it.
{{- else }}

Connections and sessions live in the pod's memory: keep replicaCount at 1.
{{- end }}
{{- end }}
{{- end }}
