{{- define "cedana-token-factory.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/part-of: cedana-token-factory
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- /* (list $ .Values.x.image): a repository naming its registry (quay.io/..., nvcr.io/...) is
pulled from it; others through imageRegistry, Docker Hub when empty. */}}
{{- define "cedana-token-factory.image" -}}
{{- $root := index . 0 }}{{- $img := index . 1 -}}
{{- $repo := $img.repository -}}
{{- if not (contains "." (first (splitList "/" $repo))) }}{{ with $root.Values.imageRegistry }}{{ $repo = printf "%s/%s" . $repo }}{{ end }}{{ end -}}
{{- if $img.digest }}{{ $repo }}@{{ $img.digest }}{{ else }}{{ $repo }}:{{ $img.tag }}{{ end }}
{{- end }}

{{- define "cedana-token-factory.imagePullSecrets" -}}
{{- $secrets := .Values.imagePullSecrets | default list -}}
{{- if .Values.imageRegistry -}}
{{- $secrets = append $secrets (dict "name" "tokenfactory-registry") -}}
{{- end -}}
{{- with $secrets }}
imagePullSecrets:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}
