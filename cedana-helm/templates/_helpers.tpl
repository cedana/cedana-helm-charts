{{/*
Expand the name of the chart.
*/}}
{{- define "cedana-helm.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Validate and return the helper AWS credentials mode. */}}
{{- define "cedana-helm.awsCredentialsMode" -}}
{{- $mode := default "static" .Values.config.awsCredentialsMode -}}
{{- if not (has $mode (list "static" "eksPodIdentity" "ambient")) -}}
{{- fail (printf "config.awsCredentialsMode must be one of static, eksPodIdentity, or ambient; got %q" $mode) -}}
{{- end -}}
{{- $mode -}}
{{- end }}

{{/* Return the host directory of the daemon's unix socket, shared with the helper pods (empty for other protocols). */}}
{{- define "cedana-helm.daemonSocketDir" -}}
{{- if eq (lower .Values.config.protocol) "unix" -}}
{{- $dir := dir .Values.config.address -}}
{{- if or (not (isAbs .Values.config.address)) (eq $dir "/") -}}
{{- fail (printf "config.address must be an absolute socket path in a dedicated directory when config.protocol is unix; got %q" .Values.config.address) -}}
{{- end -}}
{{- $dir -}}
{{- end -}}
{{- end }}

{{/* Create the name of the dedicated helper service account. */}}
{{- define "cedana-helm.daemonHelperServiceAccountName" -}}
{{- if .Values.daemonHelper.serviceAccount.create -}}
{{- required "daemonHelper.serviceAccount.name must be set" .Values.daemonHelper.serviceAccount.name -}}
{{- else -}}
{{- required "daemonHelper.serviceAccount.name must be set when create is false" .Values.daemonHelper.serviceAccount.name -}}
{{- end -}}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "cedana-helm.fullname" -}}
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
{{- define "cedana-helm.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "cedana-helm.labels" -}}
helm.sh/chart: {{ include "cedana-helm.chart" . }}
{{ include "cedana-helm.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "cedana-helm.selectorLabels" -}}
app.kubernetes.io/name: {{ include "cedana-helm.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Return secret name to be used based on provided values.
*/}}
{{- define "cedana-helm.secretName" -}}
{{- default "cedana-secrets" .Values.config.preExistingSecret -}}
{{- end -}}

# Config map helper
{{- define "cedana-helm.configMapName" -}}
{{- default "cedana-config" .Values.config.preExistingConfigMap -}}
{{- end -}}

{{/* Create the name of the CSX ConfigMap. */}}
{{- define "cedana-helm.csxConfigMapName" -}}
cedana-csx-config
{{- end -}}

{{/*
Image reference for a {repository, tag, digest} value, served through imageRegistry (Docker Hub when empty).
*/}}
{{- define "cedana-helm.image" -}}
{{- $root := index . 0 -}}
{{- $img := index . 1 -}}
{{- $repo := $img.repository -}}
{{- /* A repository that already names a registry (quay.io/acme/x, localhost:5000/x) is a mirror: kept as is. */ -}}
{{- $first := index (splitList "/" $repo) 0 -}}
{{- $named := and (contains "/" $repo) (or (contains "." $first) (contains ":" $first) (eq $first "localhost")) -}}
{{- if and $root.Values.imageRegistry (not $named) -}}
{{- $repo = printf "%s/%s" $root.Values.imageRegistry $repo -}}
{{- end -}}
{{- if $img.digest -}}
{{ $repo }}@{{ $img.digest }}
{{- else -}}
{{ $repo }}:{{ $img.tag }}
{{- end -}}
{{- end }}

{{/* Name of the spoke's Deployment, Service, ServiceAccount and RBAC. */}}
{{- define "cedana-helm.spokeName" -}}
{{- printf "%s-spoke" (include "cedana-helm.fullname" .) -}}
{{- end }}

{{/* Name of the UI's Deployment, Service and Ingress. */}}
{{- define "cedana-helm.uiName" -}}
{{- printf "%s-ui" (include "cedana-helm.fullname" .) -}}
{{- end }}

{{- define "cedana-helm.registrySecretName" -}}
{{- printf "%s-registry" (include "cedana-helm.fullname" .) -}}
{{- end }}

{{- define "cedana-helm.imagePullSecrets" -}}
{{- $secrets := .Values.imagePullSecrets | default list -}}
{{- if .Values.imageRegistry -}}
{{- $secrets = append $secrets (dict "name" (include "cedana-helm.registrySecretName" .)) -}}
{{- end -}}
{{- with $secrets }}
imagePullSecrets:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}
