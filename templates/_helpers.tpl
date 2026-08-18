{{- define "log-metrics.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Projected SA token volume. Replaces the automounted token: short-lived, bound,
kubelet-rotated, at the standard in-cluster path so client-go / in-cluster
config keeps working unchanged.
*/}}
{{- define "log-metrics.saTokenVolume" -}}
- name: sa-token
  projected:
    defaultMode: 0444
    sources:
      - serviceAccountToken:
          path: token
          expirationSeconds: {{ .Values.tokenProjection.expirationSeconds }}
      - configMap:
          name: kube-root-ca.crt
          items:
            - key: ca.crt
              path: ca.crt
      - downwardAPI:
          items:
            - path: namespace
              fieldRef:
                fieldPath: metadata.namespace
{{- end }}

{{- define "log-metrics.saTokenMount" -}}
- name: sa-token
  mountPath: /var/run/secrets/kubernetes.io/serviceaccount
  readOnly: true
{{- end }}

{{/*
Name of the secret holding the OTLP credentials: the user-provided existing
secret, or the chart-managed one built from inline otlp.* values.
*/}}
{{- define "log-metrics.otlpSecretName" -}}
{{- if .Values.otlp.existingSecret -}}
{{ .Values.otlp.existingSecret }}
{{- else -}}
{{ printf "%s-otlp" .Release.Name }}
{{- end -}}
{{- end }}
