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
Create the name of the service account to use
*/}}
{{- define "cedana-helm.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "cedana-helm.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Return secret name to be used based on provided values.
*/}}
{{- define "cedana-helm.secretName" -}}
{{- default "cedana-secrets" .Values.config.preExistingSecret -}}
{{- end -}}

# Config map helper
{{- define "cedana-helm.configMapName" -}}
{{- default "cedana-config" .Values.config.preExistingSecret -}}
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
{{- with $root.Values.imageRegistry -}}
{{- $repo = printf "%s/%s" . $repo -}}
{{- end -}}
{{- if $img.digest -}}
{{ $repo }}@{{ $img.digest }}
{{- else -}}
{{ $repo }}:{{ $img.tag }}
{{- end -}}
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

{{/*
Checkpoint signing: the mode, the Secret that holds the keys, and the names of the keys the
Job generates (those that nodes accept, and the one they sign with), as a JSON list.
*/}}
{{- define "cedana-helm.checkpointSigning" -}}
{{- $mode := .Values.config.checkpointSigning | default "off" | toString -}}
{{- if not (has $mode (list "off" "warn" "require")) -}}
{{- fail (printf "config.checkpointSigning is %q: it must be off, warn or require" $mode) -}}
{{- end -}}
{{- $mode -}}
{{- end }}

{{- define "cedana-helm.checkpointKeysSecretName" -}}
{{- .Values.config.checkpointSigningSecret | default (printf "%s-checkpoint-keys" (include "cedana-helm.fullname" .)) -}}
{{- end }}

{{- define "cedana-helm.checkpointKeyNames" -}}
{{- $signing := required "config.checkpointSigningKey names the key that checkpoints are signed with" .Values.config.checkpointSigningKey -}}
{{- $names := .Values.config.checkpointTrustedKeys | default list -}}
{{- if not (has $signing $names) -}}
{{- fail (printf "config.checkpointTrustedKeys must hold config.checkpointSigningKey (%s): a node could not restore what it signs" $signing) -}}
{{- end -}}
{{- range $names -}}
{{- if not (regexMatch "^[a-z0-9][a-z0-9_-]*$" (toString .)) -}}
{{- fail (printf "checkpoint key name %q: only a-z, 0-9, - and _ are allowed" (toString .)) -}}
{{- end -}}
{{- end -}}
{{- $names | uniq | toJson -}}
{{- end }}
