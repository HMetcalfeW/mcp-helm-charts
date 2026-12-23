{{/*
Expand the name of the chart.
*/}}
{{- define "mcp-server.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "mcp-server.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart label.
*/}}
{{- define "mcp-server.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels.
*/}}
{{- define "mcp-server.labels" -}}
helm.sh/chart: {{ include "mcp-server.chart" . }}
{{ include "mcp-server.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- include "mcp-server.commonLabels" (dict "labels" .Values.commonLabels) }}
{{- end }}

{{/*
commonLabels, each on its own line after a line break. A key the chart sets fails.
Takes (dict "labels" <commonLabels> "except" <labels that win, optional>).
*/}}
{{- define "mcp-server.commonLabels" -}}
{{- $except := .except | default dict -}}
{{- $reserved := list "helm.sh/chart" "app.kubernetes.io/name" "app.kubernetes.io/instance" "app.kubernetes.io/version" "app.kubernetes.io/managed-by" -}}
{{- range $key, $value := .labels }}
{{- if has $key $reserved }}
{{- fail (printf "commonLabels: %q is set by the chart" $key) }}
{{- end }}
{{- if not (hasKey $except $key) }}
{{ $key | quote }}: {{ $value | quote }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Selector labels.
*/}}
{{- define "mcp-server.selectorLabels" -}}
app.kubernetes.io/name: {{ include "mcp-server.name" . | quote }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
{{- end }}

{{/*
The helm test pod's labels, which the NetworkPolicy admits. The name is never
the server's, not even when a long name already ends in "-test".
*/}}
{{- define "mcp-server.testSelectorLabels" -}}
{{- $server := include "mcp-server.name" . -}}
{{- $name := printf "%s-test" ($server | trunc 58 | trimSuffix "-") -}}
{{- if eq $name $server -}}
{{- $name = printf "%s-test" ($server | trunc 52 | trimSuffix "-") -}}
{{- end -}}
app.kubernetes.io/name: {{ $name }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
{{- end }}

{{/*
An image reference. A digest set on its own replaces one already in the tag.
The image's registry goes before the repository, or else global.imageRegistry.
Takes (dict "image" <registry, repository, tag, digest> "global" .Values.global).
*/}}
{{- define "mcp-server.image" -}}
{{- $image := .image -}}
{{- $repository := $image.repository -}}
{{- with $image.registry | default (.global).imageRegistry -}}
{{- $repository = printf "%s/%s" . $repository -}}
{{- end -}}
{{- if $image.digest -}}
{{ $repository }}{{ with regexReplaceAll "@.*" (toString ($image.tag | default "")) "" }}:{{ . }}{{ end }}@{{ $image.digest }}
{{- else -}}
{{ $repository }}:{{ $image.tag }}
{{- end -}}
{{- end }}

{{/*
global.imagePullSecrets, then imagePullSecrets, one entry per name. A string
entry is a name. Empty when there are none.
*/}}
{{- define "mcp-server.imagePullSecrets" -}}
{{- $secrets := list -}}
{{- $names := list -}}
{{- range concat ((.Values.global).imagePullSecrets | default list) (.Values.imagePullSecrets | default list) -}}
{{- $secret := . -}}
{{- if kindIs "string" . -}}
{{- $secret = dict "name" . -}}
{{- end -}}
{{- if not (has $secret.name $names) -}}
{{- $names = append $names $secret.name -}}
{{- $secrets = append $secrets $secret -}}
{{- end -}}
{{- end -}}
{{- with $secrets -}}
{{- toYaml . -}}
{{- end -}}
{{- end }}

{{/*
initContainers or extraContainers. One without a securityContext key gets the
server's; nothing else of the server's is added.
Takes (dict "containers" <list> "securityContext" .Values.securityContext).
*/}}
{{- define "mcp-server.containers" -}}
{{- $containers := list -}}
{{- range .containers -}}
{{- $container := . -}}
{{- if not (hasKey . "securityContext") -}}
{{- $container = set (deepCopy .) "securityContext" $.securityContext -}}
{{- end -}}
{{- $containers = append $containers $container -}}
{{- end -}}
{{- toYaml $containers -}}
{{- end }}

{{/*
"true" when supergateway serves SSE. A native server's transport is its own.
*/}}
{{- define "mcp-server.sse" -}}
{{- if and (eq .Values.mode "supergateway") (eq .Values.server.transport "sse") -}}
true
{{- end -}}
{{- end }}

{{/*
The path MCP clients connect to. Supergateway serves SSE on /sse.
*/}}
{{- define "mcp-server.path" -}}
{{- if include "mcp-server.sse" . -}}
/sse
{{- else -}}
{{- .Values.server.path | default "/mcp" -}}
{{- end -}}
{{- end }}

{{/*
What server.extraArgs says about one supergateway flag, read as the parser of
supergateway 4.5.0 (yargs-parser) reads it: --flag, --flag=value, --flag false
and --no-flag, the last one winning. Empty when the flag is not there. "true"
for a bare flag or a true value, "false" for anything else.
Takes (dict "args" <extraArgs> "flag" <regex of the flag's name>).
*/}}
{{- define "mcp-server.extraArg" -}}
{{- $value := "" -}}
{{- $bare := false -}}
{{- $flag := .flag -}}
{{- range .args -}}
{{- if and $bare (has . (list "true" "false")) -}}
{{- $value = . -}}
{{- else if regexMatch (printf "^--%s$" $flag) . -}}
{{- $value = "true" -}}
{{- else if regexMatch (printf "^--%s=" $flag) . -}}
{{- $value = ternary "true" "false" (regexMatch `=(true|"true"|'true')$` .) -}}
{{- else if regexMatch (printf "^--no-%s$" $flag) . -}}
{{- $value = "false" -}}
{{- end -}}
{{- $bare = regexMatch (printf "^--%s$" $flag) . -}}
{{- end -}}
{{- $value -}}
{{- end }}

{{/*
"true" when a client is tied to one pod: supergateway keeps SSE connections
and stateful sessions in the pod's memory. --stateful in server.extraArgs
comes after the chart's own flags, so it wins over server.stateful.
*/}}
{{- define "mcp-server.sticky" -}}
{{- if eq .Values.mode "supergateway" -}}
{{- $flag := include "mcp-server.extraArg" (dict "args" .Values.server.extraArgs "flag" "stateful") -}}
{{- if or (ne .Values.server.transport "streamableHttp") (eq $flag "true") (and (not $flag) .Values.server.stateful) -}}
true
{{- end -}}
{{- end -}}
{{- end }}

{{/*
One probe: the timings from values, plus the handler set there (tcpSocket,
exec, grpc, then httpGet; {} counts, null does not) or else the chart's default
for the mode. A httpGet keeps the default's path when it has none and the default
is a httpGet too.
Takes (dict "probe" <values> "handler" <default handler>).
*/}}
{{- define "mcp-server.probe" -}}
{{- $probe := .probe -}}
{{- $out := omit $probe "httpGet" "tcpSocket" "grpc" "exec" -}}
{{- if not (kindIs "invalid" $probe.tcpSocket) -}}
{{- $_ := set $out "tcpSocket" (merge (dict) $probe.tcpSocket (dict "port" "http")) -}}
{{- else if not (kindIs "invalid" $probe.exec) -}}
{{- $_ := set $out "exec" $probe.exec -}}
{{- else if not (kindIs "invalid" $probe.grpc) -}}
{{- $_ := set $out "grpc" $probe.grpc -}}
{{- else if not (kindIs "invalid" $probe.httpGet) -}}
{{- $_ := set $out "httpGet" (merge (dict) $probe.httpGet (.handler.httpGet | default (dict "port" "http"))) -}}
{{- else -}}
{{- $out = merge $out .handler -}}
{{- end -}}
{{- toYaml $out -}}
{{- end }}

{{/*
Service account name.
*/}}
{{- define "mcp-server.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "mcp-server.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}
