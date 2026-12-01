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

{{/*
true when all signals go to one OTLP endpoint (otlp.endpoint / otlp.existingSecret).
*/}}
{{- define "log-metrics.singleEndpoint" -}}
{{- if or .Values.otlp.existingSecret .Values.otlp.endpoint }}true{{ end -}}
{{- end }}

{{/*
true when the chart must create the OTLP secret (inline endpoint and/or inline
basic-auth credentials, no existing secret).
*/}}
{{- define "log-metrics.createOtlpSecret" -}}
{{- if and (not .Values.otlp.existingSecret) (or .Values.otlp.endpoint .Values.otlp.basicAuth) }}true{{ end -}}
{{- end }}

{{/*
Env vars reading the OTLP secret (endpoint in single-endpoint mode, basic auth).
*/}}
{{- define "log-metrics.otlpEnv" -}}
{{- if include "log-metrics.singleEndpoint" . }}
- name: OTLP_ENDPOINT
  valueFrom:
    secretKeyRef:
      name: {{ include "log-metrics.otlpSecretName" . }}
      key: OTLP_ENDPOINT
{{- end }}
{{- if .Values.otlp.basicAuth }}
- name: OTLP_USERNAME
  valueFrom:
    secretKeyRef:
      name: {{ include "log-metrics.otlpSecretName" . }}
      key: OTLP_USERNAME
- name: OTLP_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "log-metrics.otlpSecretName" . }}
      key: OTLP_PASSWORD
{{- end }}
{{- end }}

{{/*
otlphttp exporter for one signal. Input: dict "root" $ "signal" "logs|metrics|traces"
*/}}
{{- define "log-metrics.exporter" -}}
{{- $v := .root.Values -}}
otlphttp/{{ .signal }}:
  {{- if include "log-metrics.singleEndpoint" .root }}
  endpoint: "${OTLP_ENDPOINT}"
  {{- else }}
  {{- $b := index $v.backends .signal }}
  endpoint: {{ required (printf "Set backends.%s.endpoint (or otlp.endpoint for single-endpoint mode)" .signal) $b.endpoint | quote }}
  {{- with $b.headers }}
  headers:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- end }}
  {{- if $v.otlp.basicAuth }}
  auth:
    authenticator: basicauth/client
  {{- end }}
{{- end }}

{{/*
basicauth client extension (shared by both collectors).
*/}}
{{- define "log-metrics.basicAuthExtension" -}}
{{- if .Values.otlp.basicAuth }}
basicauth/client:
  client_auth:
    username: "${OTLP_USERNAME}"
    password: "${OTLP_PASSWORD}"
{{- end }}
{{- end }}
