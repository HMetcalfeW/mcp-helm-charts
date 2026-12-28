{{- define "mcp-common.deployment" -}}
{{- if eq .Values.mode "supergateway" }}
{{- $command := required "command is required in supergateway mode — set to the stdio MCP server command (e.g., 'uvx mcp-server-fetch')" .Values.command -}}
{{- end }}
{{- if and (include "mcp-common.sticky" .) (gt (int .Values.replicaCount) 1) (ne (toString .Values.service.sessionAffinity) "ClientIP") }}
{{- fail "replicaCount above 1 with server.transport sse or server.stateful true needs service.sessionAffinity ClientIP: supergateway keeps each client's connection or session in one pod's memory, and without it the Service would send the next request to another pod" }}
{{- end }}
{{- if and .Values.existingSecret .Values.secrets }}
{{- fail "set existingSecret or secrets, not both: with existingSecret the chart creates no Secret, so the values under secrets would be dropped" }}
{{- end }}
{{- $portNames := list "http" }}
{{- range .Values.extraPorts }}
{{- if has .name $portNames }}
{{- fail (printf "extraPorts: the port name %q is already in use. Each extra port needs its own name, and http is the main port's" .name) }}
{{- end }}
{{- $portNames = append $portNames .name }}
{{- end }}
{{- $files := (.Values.config).files }}
{{- $configPath := (.Values.config).mountPath | default "/config" }}
{{- $persistence := .Values.persistence | default dict }}
{{- $dataPath := $persistence.mountPath | default "/data" }}
{{- range .Values.extraVolumes }}
{{- if eq .name "tmp" }}
{{- fail "extraVolumes: the name tmp is taken by the chart's own /tmp volume" }}
{{- end }}
{{- if or (and $files (eq .name "config")) (and $persistence.enabled (eq .name "data")) }}
{{- fail (printf "extraVolumes: the name %s is taken by the chart's own volume" .name) }}
{{- end }}
{{- end }}
{{- range .Values.extraVolumeMounts }}
{{- if eq (clean .mountPath) "/tmp" }}
{{- fail "extraVolumeMounts: /tmp is already mounted by the chart" }}
{{- end }}
{{- end }}
{{- $mounted := list "/tmp" }}
{{- range .Values.extraVolumeMounts }}
{{- $mounted = append $mounted (clean .mountPath) }}
{{- end }}
{{- $chartMounts := list }}
{{- if $files }}
{{- $chartMounts = append $chartMounts (dict "key" "config" "path" $configPath) }}
{{- end }}
{{- if $persistence.enabled }}
{{- $chartMounts = append $chartMounts (dict "key" "persistence" "path" $dataPath) }}
{{- end }}
{{- range $chartMounts }}
{{- if has (clean .path) $mounted }}
{{- fail (printf "%s.mountPath %q is already mounted" .key .path) }}
{{- end }}
{{- $mounted = append $mounted (clean .path) }}
{{- end }}
{{- $strategy := .Values.strategy }}
{{- $podSecurity := .Values.podSecurityContext }}
{{- if $persistence.enabled }}
{{- if not (has "ReadWriteMany" $persistence.accessModes) }}
{{- if or (gt (int .Values.replicaCount) 1) (.Values.autoscaling).enabled }}
{{- fail "persistence with more than one replica needs ReadWriteMany in persistence.accessModes: a ReadWriteOnce volume attaches to one node" }}
{{- end }}
{{- /* A strategy without a type is RollingUpdate to Kubernetes. */}}
{{- if and $strategy (ne (toString $strategy.type) "Recreate") }}
{{- fail "persistence with a ReadWriteOnce volume needs strategy.type Recreate: a rolling update starts the new pod while the old one still holds the volume" }}
{{- end }}
{{- $strategy = $strategy | default (dict "type" "Recreate") }}
{{- end }}
{{- $podSecurity = deepCopy ($podSecurity | default dict) }}
{{- /* With no ID in the values the platform assigns them (OpenShift), and would refuse a group of ours. */}}
{{- $hasID := false }}
{{- range list $podSecurity (.Values.securityContext | default dict) }}
{{- if not (and (kindIs "invalid" .runAsUser) (kindIs "invalid" .runAsGroup)) }}
{{- $hasID = true }}
{{- end }}
{{- end }}
{{- if and $hasID (kindIs "invalid" $podSecurity.fsGroup) }}
{{- /* Not "default": group 0 is a set value. */}}
{{- $group := $podSecurity.runAsGroup }}
{{- if kindIs "invalid" $group }}
{{- $group = 10001 }}
{{- end }}
{{- $_ := set $podSecurity "fsGroup" $group }}
{{- if kindIs "invalid" $podSecurity.fsGroupChangePolicy }}
{{- $_ := set $podSecurity "fsGroupChangePolicy" "OnRootMismatch" }}
{{- end }}
{{- end }}
{{- end }}
{{- /* Kubernetes' own default, written out: Helm 4 can only remove fields it set, as Recreate needs. */}}
{{- $strategy = $strategy | default (dict "type" "RollingUpdate") }}
{{- if and (eq (toString $strategy.type) "RollingUpdate") (kindIs "invalid" $strategy.rollingUpdate) }}
{{- /* merge writes into the new dict, not into the user's values. */}}
{{- $strategy = merge (dict "rollingUpdate" (dict "maxSurge" "25%" "maxUnavailable" "25%")) $strategy }}
{{- end }}
{{- $containerNames := list .Chart.Name }}
{{- range $list := list "initContainers" "extraContainers" }}
{{- range index $.Values $list }}
{{- if has .name $containerNames }}
{{- fail (printf "%s: the container name %q is already in use" $list .name) }}
{{- end }}
{{- $containerNames = append $containerNames .name }}
{{- end }}
{{- end }}
{{- $envNames := list }}
{{- range .Values.extraEnv }}
{{- $envNames = append $envNames .name }}
{{- end }}
{{- $setHome := and (eq .Values.mode "supergateway") (not (hasKey (.Values.env | default dict) "HOME")) (not (hasKey (.Values.secrets | default dict) "HOME")) (not (has "HOME" $envNames)) }}
{{- $health := .Values.server.healthEndpoint | default (ternary "/health" "" (eq .Values.mode "supergateway")) }}
{{- $tcp := dict "tcpSocket" (dict "port" "http") }}
{{- $ready := $tcp }}
{{- if $health }}
{{- $ready = dict "httpGet" (dict "path" $health "port" "http") }}
{{- end }}
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "mcp-common.fullname" . | quote }}
  labels:
    {{- include "mcp-common.labels" . | nindent 4 }}
  {{- with .Values.deploymentAnnotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  {{- /* The autoscaler owns the count: setting it here would reset it on every upgrade. */}}
  {{- if not (.Values.autoscaling).enabled }}
  replicas: {{ .Values.replicaCount }}
  {{- end }}
  {{- if not (kindIs "invalid" .Values.revisionHistoryLimit) }}
  revisionHistoryLimit: {{ int64 .Values.revisionHistoryLimit }}
  {{- end }}
  {{- with .Values.minReadySeconds }}
  minReadySeconds: {{ int64 . }}
  {{- end }}
  strategy:
    {{- toYaml $strategy | nindent 4 }}
  selector:
    matchLabels:
      {{- include "mcp-common.selectorLabels" . | nindent 6 }}
  template:
    metadata:
      {{- $annotations := dict }}
      {{- if .Values.env }}
      {{- $_ := set $annotations "checksum/config" (include (print $.Template.BasePath "/configmap.yaml") . | sha256sum) }}
      {{- end }}
      {{- if and .Values.secrets (not .Values.existingSecret) }}
      {{- $_ := set $annotations "checksum/secret" (include (print $.Template.BasePath "/secret.yaml") . | sha256sum) }}
      {{- end }}
      {{- if $files }}
      {{- $_ := set $annotations "checksum/files" (include (print $.Template.BasePath "/configmap-files.yaml") . | sha256sum) }}
      {{- end }}
      {{- with .Values.podAnnotations }}
      {{- range $k, $v := . }}
      {{- $_ := set $annotations $k $v }}
      {{- end }}
      {{- end }}
      {{- if $annotations }}
      annotations:
        {{- toYaml $annotations | nindent 8 }}
      {{- end }}
      labels:
        {{- include "mcp-common.selectorLabels" . | nindent 8 }}
        {{- with include "mcp-common.commonLabels" (dict "labels" .Values.commonLabels "except" .Values.podLabels) | trim }}
        {{- . | nindent 8 }}
        {{- end }}
        {{- with .Values.podLabels }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
    spec:
      terminationGracePeriodSeconds: {{ .Values.terminationGracePeriodSeconds }}
      {{- with .Values.priorityClassName }}
      priorityClassName: {{ . | quote }}
      {{- end }}
      serviceAccountName: {{ include "mcp-common.serviceAccountName" . | quote }}
      automountServiceAccountToken: {{ .Values.serviceAccount.automount | default false }}
      enableServiceLinks: {{ .Values.enableServiceLinks | default false }}
      {{- with include "mcp-common.imagePullSecrets" . }}
      imagePullSecrets:
        {{- . | nindent 8 }}
      {{- end }}
      {{- with .Values.runtimeClassName }}
      runtimeClassName: {{ . | quote }}
      {{- end }}
      {{- with .Values.hostAliases }}
      hostAliases:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.dnsPolicy }}
      dnsPolicy: {{ . }}
      {{- end }}
      {{- with .Values.dnsConfig }}
      dnsConfig:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      securityContext:
        {{- toYaml $podSecurity | nindent 8 }}
      {{- with .Values.initContainers }}
      initContainers:
        {{- include "mcp-common.containers" (dict "containers" . "securityContext" $.Values.securityContext) | nindent 8 }}
      {{- end }}
      containers:
        - name: {{ .Chart.Name | quote }}
          securityContext:
            {{- toYaml .Values.securityContext | nindent 12 }}
          image: "{{ include "mcp-common.image" (dict "image" .Values.image "global" .Values.global) }}"
          imagePullPolicy: {{ .Values.image.pullPolicy }}
          {{- if eq .Values.mode "supergateway" }}
          args:
            - "--stdio"
            - {{ .Values.command | quote }}
            - "--port"
            - {{ .Values.server.port | quote }}
            - "--outputTransport"
            - {{ .Values.server.transport | quote }}
            - "--healthEndpoint"
            - {{ $health | quote }}
            {{- if eq (toString .Values.server.healthCheck) "server" }}
            - "--healthCheck"
            - "server"
            {{- end }}
            {{- if and (eq .Values.server.transport "streamableHttp") .Values.server.path (not (include "mcp-common.extraArg" (dict "args" .Values.server.extraArgs "flag" "streamable(H|-h)ttp(P|-p)ath"))) }}
            - "--streamableHttpPath"
            - {{ .Values.server.path | quote }}
            {{- end }}
            {{- if and .Values.server.stateful (eq .Values.server.transport "streamableHttp") }}
            {{- if not (include "mcp-common.extraArg" (dict "args" .Values.server.extraArgs "flag" "stateful")) }}
            - "--stateful"
            {{- end }}
            {{- if and .Values.server.sessionTimeout (not (include "mcp-common.extraArg" (dict "args" .Values.server.extraArgs "flag" "session(T|-t)imeout"))) }}
            - "--sessionTimeout"
            - {{ int64 .Values.server.sessionTimeout | quote }}
            {{- end }}
            {{- end }}
            {{- with .Values.server.extraArgs }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
          {{- else }}
          {{- with .Values.nativeCommand }}
          command:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with .Values.nativeArgs }}
          args:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- end }}
          ports:
            - name: http
              containerPort: {{ .Values.server.port }}
              protocol: TCP
            {{- range .Values.extraPorts }}
            - name: {{ .name | quote }}
              containerPort: {{ .containerPort }}
              protocol: TCP
            {{- end }}
          {{- if or $setHome .Values.extraEnv }}
          env:
            {{- if $setHome }}
            - name: HOME
              value: /tmp
            {{- end }}
            {{- with .Values.extraEnv }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
          {{- end }}
          {{- if or .Values.env .Values.secrets .Values.existingSecret .Values.extraEnvFrom }}
          envFrom:
            {{- if .Values.env }}
            - configMapRef:
                name: {{ include "mcp-common.fullname" . }}-config
            {{- end }}
            {{- if or .Values.secrets .Values.existingSecret }}
            - secretRef:
                name: {{ .Values.existingSecret | default (printf "%s-secrets" (include "mcp-common.fullname" .)) | quote }}
            {{- end }}
            {{- with .Values.extraEnvFrom }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
          {{- end }}
          {{- if not (kindIs "invalid" .Values.startupProbe) }}
          startupProbe:
            {{- include "mcp-common.probe" (dict "probe" .Values.startupProbe "handler" $tcp) | nindent 12 }}
          {{- end }}
          {{- if not (kindIs "invalid" .Values.livenessProbe) }}
          livenessProbe:
            {{- include "mcp-common.probe" (dict "probe" .Values.livenessProbe "handler" $tcp) | nindent 12 }}
          {{- end }}
          {{- if not (kindIs "invalid" .Values.readinessProbe) }}
          readinessProbe:
            {{- include "mcp-common.probe" (dict "probe" .Values.readinessProbe "handler" $ready) | nindent 12 }}
          {{- end }}
          {{- with .Values.lifecycle }}
          lifecycle:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          resources:
            {{- toYaml .Values.resources | nindent 12 }}
          volumeMounts:
            - name: tmp
              mountPath: /tmp
            {{- if $files }}
            - name: config
              mountPath: {{ $configPath | quote }}
              readOnly: true
            {{- end }}
            {{- if $persistence.enabled }}
            - name: data
              mountPath: {{ $dataPath | quote }}
            {{- end }}
            {{- with .Values.extraVolumeMounts }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
        {{- with .Values.extraContainers }}
        {{- include "mcp-common.containers" (dict "containers" . "securityContext" $.Values.securityContext) | nindent 8 }}
        {{- end }}
      volumes:
        - name: tmp
          emptyDir:
            {{- if eq .Values.mode "supergateway" }}
            medium: Memory
            sizeLimit: 512Mi
            {{- else }}
            sizeLimit: 128Mi
            {{- end }}
        {{- if $files }}
        - name: config
          configMap:
            name: {{ include "mcp-common.fullname" . }}-files
        {{- end }}
        {{- if $persistence.enabled }}
        - name: data
          persistentVolumeClaim:
            claimName: {{ $persistence.existingClaim | default (printf "%s-data" (include "mcp-common.fullname" .)) | quote }}
        {{- end }}
        {{- with .Values.extraVolumes }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      {{- with .Values.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.affinity }}
      affinity:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.topologySpreadConstraints }}
      topologySpreadConstraints:
        {{- range . }}
        {{- $constraint := . }}
        {{- if kindIs "invalid" .labelSelector }}
        {{- $selector := dict "matchLabels" (include "mcp-common.selectorLabels" $ | fromYaml) }}
        {{- $constraint = set (deepCopy .) "labelSelector" $selector }}
        {{- end }}
        {{- toYaml (list $constraint) | nindent 8 }}
        {{- end }}
      {{- end }}
{{- end }}
