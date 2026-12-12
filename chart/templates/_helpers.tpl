{{/*
Expand the name of the chart.
*/}}
{{- define "bug-bounty-box.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "bug-bounty-box.fullname" -}}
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
Create chart name and version as used by the chart label.
*/}}
{{- define "bug-bounty-box.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "bug-bounty-box.labels" -}}
helm.sh/chart: {{ include "bug-bounty-box.chart" . }}
{{ include "bug-bounty-box.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "bug-bounty-box.selectorLabels" -}}
app.kubernetes.io/name: {{ include "bug-bounty-box.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
INTERNAL KasmVNC credential. KasmVNC has no passwordless mode, so the chart
uses one fixed credential that is set as VNC_PW on the kasmvnc container and
injected by nginx into every request it proxies -- users never authenticate
against KasmVNC and it is intentionally not configurable. KasmVNC itself only
listens on the pod's loopback, so only nginx can reach it.
*/}}
{{- define "bug-bounty-box.kasmvncUser" -}}kasm_user{{- end }}
{{- define "bug-bounty-box.kasmvncPassword" -}}server-browser-internal{{- end }}

{{/*
Image of the bug-bounty-box (terminal, caido and init steps).
*/}}
{{- define "bug-bounty-box.image" -}}
{{ .Values.image.repository }}:{{ required "image.tag must be set (no latest)" (.Values.image.tag | default .Chart.AppVersion) }}
{{- end }}

{{/*
Hostnames of the three routes.
*/}}
{{- define "bug-bounty-box.terminalHost" -}}
{{ .Values.httpRoute.terminal.hostname | default .Values.hostname }}
{{- end }}
{{- define "bug-bounty-box.desktopHost" -}}
{{- if .Values.httpRoute.desktop.hostname -}}{{ .Values.httpRoute.desktop.hostname }}{{- else if .Values.hostname -}}desktop.{{ .Values.hostname }}{{- end -}}
{{- end }}
{{- define "bug-bounty-box.caidoHost" -}}
{{- if .Values.httpRoute.caido.hostname -}}{{ .Values.httpRoute.caido.hostname }}{{- else if .Values.hostname -}}caido.{{ .Values.hostname }}{{- end -}}
{{- end }}

{{/*
extraMounts volumeMounts for one container: include with
(dict "root" . "container" "terminal").
*/}}
{{- define "bug-bounty-box.extraMounts" -}}
{{- $c := .container -}}
{{- range .root.Values.extraMounts }}
{{- if has $c (default (list "terminal") .containers) }}
- name: {{ .name }}
  mountPath: {{ .mountPath }}
  {{- with .subPath }}
  subPath: {{ . }}
  {{- end }}
  readOnly: {{ .readOnly | default false }}
{{- end }}
{{- end }}
{{- end }}
