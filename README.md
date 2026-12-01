# log-metrics

OpenTelemetry logs, metrics & traces collection: a daemonset
`OpenTelemetryCollector` (logs + metrics) plus a standalone `TargetAllocator` CR,
and a **traces collector** (`deployment`, OTLP receivers) for applications, with
RBAC and non-automounted, projected service account tokens.

## Backends (one endpoint per signal)

| Signal | Value | Default |
|---|---|---|
| logs | `backends.logs.endpoint` | `http://loki.observability.svc.cluster.local:3100/otlp` |
| metrics | `backends.metrics.endpoint` | `http://mimir-distributor.observability.svc.cluster.local:8080/otlp` |
| traces | `backends.traces.endpoint` | `http://tempo.observability.svc.cluster.local:4318` |

The defaults point to the monitoring stack (Loki / Mimir / Tempo in namespace `observability`).
The `otlphttp` exporters append `/v1/logs`, `/v1/metrics`, `/v1/traces`. Each backend accepts
`headers` (e.g. `X-Scope-OrgID`). In volumes-only mode (no Mimir), set
`backends.metrics.endpoint` to Prometheus' OTLP receiver
(`http://kps-prometheus.observability.svc.cluster.local:9090/api/v1/otlp`, which must be enabled).

**Single-endpoint mode** (previous behaviour): set `otlp.endpoint` or `otlp.existingSecret`,
and all three signals go to that endpoint (`backends` is ignored). `otlp.basicAuth` applies to
every exporter in both modes.

## Traces collector

Applications send OTLP traces to:
- gRPC: `otel-traces-collector.<namespace>.svc:4317`
- HTTP: `otel-traces-collector.<namespace>.svc:4318`

The collector adds k8s metadata (`k8sattributes`: namespace, pod, deployment… from the sender's
pod IP) and the `environment` attribute, then forwards to `backends.traces`.

| Value | Default | Notes |
|---|---|---|
| `tracesCollector.enabled` | `true` | Deployment + Service (`<name>-collector`) created by the operator. |
| `tracesCollector.replicas` / `autoscaler` | `2` / `{}` | `autoscaler: {minReplicas, maxReplicas, targetCPUUtilization}` replaces `replicas`. |
| `tracesCollector.receivers.otlp.{grpc,http}` | both on, `:4317` / `:4318` | |
| `tracesCollector.k8sAttributes.enabled` | `true` | Own SA `traces-collector` + read-only ClusterRole (pods, namespaces, nodes, workloads). |
| `tracesCollector.samplingPercentage` | `100` | < 100 adds a `probabilistic_sampler`. |
| `tracesCollector.image` / `securityContext` / `podSecurityContext` / `priorityClassName` / `nodeSelector` / `tolerations` / `memoryLimitMib` | same as `collector.*` | |
| `serviceAccounts.tracesCollector.*` | `create: true`, `automountToken: false` | Projected short-lived token, like the other SAs. |

## Requirements

- opentelemetry-operator **>= v0.158.0 bundle** (or any version shipping and
  reconciling the standalone `targetallocators.opentelemetry.io` CRD).
- Backends: by default the monitoring stack's Loki / Mimir / Tempo (see above). Or a single
  OTLP endpoint: set `otlp.endpoint` inline (the chart creates the secret) or point
  `otlp.existingSecret` at a secret in the release namespace containing `OTLP_ENDPOINT`
  (+ `OTLP_USERNAME`/`OTLP_PASSWORD` when `otlp.basicAuth: true`).

## Install

```sh
# per-signal backends (defaults: monitoring stack in "observability")
helm install otel ./chart -n otel --create-namespace --set environment=prod

# single OTLP endpoint with credentials from a secret
helm install otel ./chart -n otel --create-namespace \
  --set environment=prod \
  --set otlp.existingSecret=opentelemetry-credentials --set otlp.basicAuth=true
```

## Notable values

| Value | Default | Notes |
|---|---|---|
| `environment` | — | **Required.** Resource attribute on all telemetry. |
| `otlp.existingSecret` | `""` | Existing secret with `OTLP_ENDPOINT` (+ user/pass keys). Takes precedence over inline values. **Recommended in production** - inline credentials live in values files and the Helm release secret. |
| `backends.{logs,metrics,traces}.endpoint` / `.headers` | monitoring stack services | One OTLP/HTTP endpoint per signal (ignored in single-endpoint mode). |
| `otlp.endpoint` | `""` | Single-endpoint mode: chart creates secret `<release>-otlp`; all signals go there. |
| `otlp.basicAuth` | `false` | When `true`, requires `otlp.username`/`otlp.password` (or the keys in the existing secret) and wires the basicauth extension into the exporter. |
| `imagePullSecrets` | `[]` | Applied to **both service accounts** (the OTel CRs have no `spec.imagePullSecrets`; pods inherit from the SA). No effect on SAs with `create: false`. |
| `collector.image` | `ghcr.io/.../opentelemetry-collector-contrib:0.158.0` | Deliberately the **contrib** distro - the operator's core default lacks hostmetrics/kubeletstats/filelog/basicauth and won't start with this config. |
| `targetAllocator.image` | `ghcr.io/.../target-allocator:0.158.0` | Operator's built-in default for v0.158.0, pinned explicitly. |
| `collector.securityContext` / `podSecurityContext` | `{}` | Container / pod level; same pair under `targetAllocator.*`. Empty = operator defaults. |
| `serviceAccounts.*.automountToken` | `false` | When false, a short-lived bound token is projected at the standard in-cluster path instead of the legacy automount. |
| `tokenProjection.expirationSeconds` | `3607` | Projected token lifetime (kubelet rotates). |
| `collector.memoryLimitMib` | `1200` | Container memory limit; `GOMEMLIMIT` = limit × `gomemlimitRatio`. |
| `collector.tolerations` | site-specific list | Override per cluster. |
| `collector.logFilterExpr` | `body matches "PassthroughCluster"` | Set to `""` to disable log filtering. |
| `collector.debugExporter` | `true` | Disable in production to reduce noise. |
| `collector.logsCollection.enabled` / `collector.hostMetrics.enabled` | `true` | Each `true` requires a read-only hostPath (`/var/log/pods` / `/`). Set `false` on clusters whose admission policies block hostPath; kubeletstats + prometheus metrics keep working without any hostPath. |
| `targetAllocator.enabled` | `true` | When `false`: no TargetAllocator CR, SA or RBAC; the collector drops the TA label and the `target_allocator` receiver config, so prometheus only scrapes collector self-metrics (no ServiceMonitor/PodMonitor discovery). |
| `targetAllocator.replicas` | `1` | Per-node allocation strategy. |
| `collector.priorityClassName` / `targetAllocator.priorityClassName` | `""` | Empty omits the field. Consider `system-node-critical` (collector) in production so telemetry survives node-pressure eviction. |
| `rbac.create` | `true` | ClusterRoles/Bindings (names = SA names; override SA names to install to several namespaces in one cluster). |

## Restrictive admission policies (Azure Policy / Gatekeeper, PSA, Kyverno)

Two common policies affect this chart:

**Block automounting of SA tokens** (e.g. Azure `k8sazurev2blockautomounttoken`):
the chart already sets `automountServiceAccountToken: false` on both
ServiceAccounts and projects short-lived bound tokens instead - a stronger
posture than the policy enforces. However, this template flags pods whose
*pod-level* field is unset, and the OpenTelemetry CRDs expose no way to set
it (verified through operator v0.158.0). Exempt the release namespace from
that policy assignment.

**Block hostPath volumes** (e.g. Azure `k8sazurev3hostfilesystem`): pod log
collection inherently requires reading `/var/log/pods` from the node - the
same requirement as fluent-bit, promtail, or Azure's own ama-logs agent.
Either allow the paths read-only in the policy parameters
(`/var/log/pods` for logs, `/` for hostmetrics), exempt the namespace, or
disable the features (`collector.logsCollection.enabled=false`,
`collector.hostMetrics.enabled=false`) - the chart then renders no hostPath
volumes at all and cluster metrics via kubeletstats/prometheus still work.

## How the target allocator is wired

The collector carries the label
`opentelemetry.io/target-allocator: <collector name>`, which links it to the
standalone `TargetAllocator` CR. The operator rewrites the collector's
prometheus receiver to point at the `<name>-targetallocator` service and
generates the TA's scrape configs from the collector's config. The standalone
CR (unlike the embedded `spec.targetAllocator`) exposes `volumes`/`volumeMounts`,
which is what makes `automountServiceAccountToken: false` possible for the TA.
