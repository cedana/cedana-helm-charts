{{/*
Expand the name of the chart.
*/}}
{{- define "cedana-helm.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Return the host directory of the daemon's unix socket, shared with the helper pods (empty for other protocols). */}}
{{- define "cedana-helm.daemonSocketDir" -}}
{{- if eq .Values.daemon.protocol "unix" -}}
{{- $dir := dir .Values.daemon.address -}}
{{- if or (not (isAbs .Values.daemon.address)) (eq $dir "/") -}}
{{- fail (printf "daemon.address must be an absolute socket path in a dedicated directory when daemon.protocol is unix; got %q" .Values.daemon.address) -}}
{{- end -}}
{{- $dir -}}
{{- end -}}
{{- end }}

{{/*
A size such as 8Gi, in MiB. The schema allows no other unit than Mi, Gi and Ti.
*/}}
{{- define "cedana-helm.mebibytes" -}}
{{- $unit := regexFind "[MGT]i$" . -}}
{{- mul (trimSuffix $unit . | int64) (get (dict "Mi" 1 "Gi" 1024 "Ti" 1048576) $unit) -}}
{{- end }}

{{/*
Where a workload's pods go, from its section's {nodeSelector, tolerations, affinity}.
*/}}
{{- define "cedana-helm.scheduling" -}}
{{- with .nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .affinity }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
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

{{/* Name of the Secret with the S3 secret access key. */}}
{{- define "cedana-helm.secretName" -}}
{{- default "cedana-secrets" .Values.aws.existingSecret -}}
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

{{/* Name of the ServiceAccount of the job that upgrades Cedana. */}}
{{- define "cedana-helm.upgraderName" -}}
{{- printf "%s-upgrader" (include "cedana-helm.fullname" .) -}}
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

{{/*
The pull secrets of what runs on helm uninstall. The login is a Secret of its own: Helm deletes the
release's while the nodes may still have to pull, and an uninstall that was interrupted has already.
*/}}
{{- define "cedana-helm.uninstallPullSecrets" -}}
{{- $secrets := .Values.imagePullSecrets | default list -}}
{{- if .Values.imageRegistry -}}
{{- $secrets = append $secrets (dict "name" (printf "%s-uninstall" (include "cedana-helm.registrySecretName" .))) -}}
{{- end -}}
{{- with $secrets }}
imagePullSecrets:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Changes with what the helper reads once, at its start, so that a change restarts it. Not a checksum of
the ConfigMap, whose labels change with every chart version.
*/}}
{{- define "cedana-helm.helperChecksum" -}}
{{- with .Values -}}
{{- list .daemon .checkpoint .gpu .criu .plugins .aws .host .helper.serviceAccount .csx.address | toJson | sha256sum -}}
{{- end -}}
{{- end }}

{{/*
How a release that writes the formats of .release judges a checkpoint of the formats of .checkpoint, as its
worst part goes: 0 not known, 1 restorable, 2 expiring (in the oldest format it reads), 3 too new, 4 too old.
The spoke judges the same way (cedana-propagator's internal/formats).
*/}}
{{- define "cedana-helm.restorability" -}}
{{- $worst := 0 -}}
{{- range $part, $format := .checkpoint -}}
{{- $now := get $.release $part | int -}}
{{- if $now -}}
{{- $behind := sub $now (int $format) -}}
{{- $worst = max $worst (ternary 4 (ternary 3 (ternary 2 1 (eq $behind 4)) (lt $behind 0)) (gt $behind 4)) -}}
{{- end -}}
{{- end -}}
{{- $worst -}}
{{- end }}

{{/*
What this release can restore of the checkpoints the cluster has, which the spoke keeps in a ConfigMap. The
notes say it after an upgrade, and before one with --dry-run=server.
*/}}
{{- define "cedana-helm.checkpointNotes" -}}
{{- $kept := lookup "v1" "ConfigMap" .Release.Namespace (printf "%s-checkpoints" (include "cedana-helm.spokeName" .)) -}}
{{- if and .Release.IsUpgrade $kept -}}
{{- $kept = get ($kept.data | default dict) "checkpoints.json" | default "{}" | fromJson -}}
{{- $release := dict -}}
{{- range splitList "," (index .Chart.Annotations "cedana.ai/checkpoint-formats") -}}
{{- $_ := set $release (splitList "=" . | first) (splitList "=" . | last) -}}
{{- end -}}
{{- $can := 0 -}}{{- $expiring := 0 -}}{{- $lost := 0 -}}{{- $bytes := 0 -}}{{- $newer := 0 -}}
{{- range $kept.checkpoints -}}
{{- $n := int64 .checkpoints -}}
{{- $now := include "cedana-helm.restorability" (dict "checkpoint" .formats "release" $release) | int -}}
{{- $was := include "cedana-helm.restorability" (dict "checkpoint" .formats "release" ($kept.release | default dict)) | int -}}
{{- if or (eq $now 1) (eq $now 2) -}}{{- $can = add $can $n -}}{{- end -}}
{{- if eq $now 2 -}}{{- $expiring = add $expiring $n -}}{{- end -}}
{{- if and (eq $now 3) (or (eq $was 1) (eq $was 2)) -}}{{- $newer = add $newer $n -}}{{- end -}}
{{- if and (eq $now 4) (or (eq $was 1) (eq $was 2)) -}}{{- $lost = add $lost $n -}}{{- $bytes = add $bytes (int64 .bytes) -}}{{- end -}}
{{- end -}}
{{- if $lost }}

WARNING: {{ $lost }} checkpoint{{ if ne (int $lost) 1 }}s{{ end }} ({{ divf $bytes 1073741824 | printf "%.1f" }} GiB) that the release before could restore {{ if eq (int $lost) 1 }}is{{ else }}are{{ end }} too old for this one.
Restore from {{ if eq (int $lost) 1 }}it{{ else }}them{{ end }} on that release. To go back to it: helm -n {{ .Release.Namespace }} rollback {{ .Release.Name }} REVISION
(its number is in: helm -n {{ .Release.Namespace }} history {{ .Release.Name }})
{{- end }}
{{- if $newer }}

WARNING: {{ $newer }} checkpoint{{ if ne (int $newer) 1 }}s were{{ else }} was{{ end }} written by a newer release than this one, which can't restore {{ if eq (int $newer) 1 }}it{{ else }}them{{ end }}.
Upgrade again to restore from {{ if eq (int $newer) 1 }}it{{ else }}them{{ end }}.
{{- end }}
{{- if $can }}

This release can restore {{ $can }} of the cluster's checkpoints.
{{- if $expiring }} {{ $expiring }} of them expire{{ if eq (int $expiring) 1 }}s{{ end }}: the next release that
changes a format can't restore {{ if eq (int $expiring) 1 }}it{{ else }}them{{ end }}. Checkpoint those workloads again before that upgrade.
{{- end }}
{{- end }}
{{- end }}
{{- end }}
