# Logging

Container logs and Kubernetes events are collected by **Grafana Alloy**, stored in **Loki** and
searched in **Grafana**. Prometheus answers *that* something is wrong (metrics, alerts), the
logs answer *why*.

```
Pods ──/metrics──► Prometheus ──┐
                                ├──► Grafana
Pods ──stdout──► Alloy ──► Loki ┘
```

| Component | Path                            | Chart                                   |
|-----------|---------------------------------|-----------------------------------------|
| Loki      | `monitoring/controllers/loki`   | `loki` from `grafana-community`         |
| Alloy     | `monitoring/controllers/alloy`  | `alloy` from `grafana`                  |

Both run in the `monitoring` namespace and are part of the `monitoring` Application (wave 2).

---

## Loki

- **Monolithic mode:** one `loki-0` StatefulSet pod, no gateway, no caches. The scalable
  modes need object storage and only pay off far beyond a single node.
- **Storage:** filesystem on a 10Gi PVC (`local-path`).
- **Retention:** 7 days, enforced by the compactor (`retention_enabled: true`).
- **Single tenant:** `auth_enabled: false`, so no `X-Scope-OrgID` header is needed.
- **Endpoint:** `http://loki.monitoring.svc:3100` (push: `/loki/api/v1/push`).

### Chart repository

As of March 2026 the OSS Loki chart lives in
[grafana-community/helm-charts](https://github.com/grafana-community/helm-charts)
(`https://grafana-community.github.io/helm-charts`). The `loki` chart in
`grafana.github.io/helm-charts` is now maintained for Grafana Enterprise Logs only – do not
switch back to it.

### Schema

`loki.schemaConfig` is required, the chart sets none. Never edit an existing entry: to change
the schema, append a new entry with a `from` date in the future. Loki reads older data with the
old entry.

---

## Privacy

The privacy policy of [`mental`](apps.md#mental) makes two promises about logs. Change the policy
first if one of them has to change:

| Promise                                       | Set in                                                                  |
|-----------------------------------------------|-------------------------------------------------------------------------|
| Logs are deleted after 7 days                 | `loki.limits_config.retention_period` in `monitoring/controllers/loki/values.yaml` |
| No IP address and no user agent of a visitor in the access log | `accessLog.fields` in `infrastructure/controllers/traefik/values.yaml` |

So the access log cannot show **who** sent a request, only what was requested, when and with which result.

---

## Alloy

A DaemonSet that reads container logs through the Kubernetes API (`loki.source.kubernetes`),
so it needs no `hostPath` mounts. It also ships Kubernetes events
(`loki.source.kubernetes_events`), which the API server itself drops after about an hour.

The pipeline lives in `alloy.configMap.content` in `values.yaml`:

```
discovery.kubernetes → discovery.relabel → loki.source.kubernetes → loki.write
```

### Labels

| Label       | Source                              |
|-------------|-------------------------------------|
| `namespace` | Pod namespace                       |
| `pod`       | Pod name                            |
| `container` | Container name                      |
| `app`       | `app.kubernetes.io/name` pod label  |

Loki indexes **labels only**, not the log text. Keep labels few and low-cardinality – never
turn request IDs, user IDs or similar values into labels. Filter those with a line filter
instead.

---

## Grafana

The Loki datasource is provisioned through `grafana.additionalDataSources` in
`monitoring/controllers/kube-prometheus-stack/values.yaml` with the fixed `uid: loki`.
Dashboards and alert rules reference it by this uid.

The Loki chart ships its own dashboards as ConfigMaps (label `grafana_dashboard: "1"`). Useful
on a single node: **Loki / Logs** and **Loki / Operational**. Dashboards for bloom filters and
recording rules stay empty.
Own dashboards and how to add them: [dashboards.md](dashboards.md).

### Queries (Explore → Loki)

```logql
{namespace="cert-manager"}                          # all logs of a namespace
{namespace="traefik"} |= "error"                    # line contains "error"
{app="podinfo"} | json | level="error"              # parse JSON logs, filter a field
{job="loki.source.kubernetes_events"}               # Kubernetes events
sum by (namespace) (count_over_time({namespace=~".+"} |= "error" [5m]))  # errors per namespace
```

---

## Monitoring the pipeline

Loki and Alloy both ship a `ServiceMonitor`, so their own metrics are scraped by Prometheus
(Status → Targets, both should be `UP`).

---

## Troubleshooting

| Symptom                                   | Cause / fix                                                                                     |
|-------------------------------------------|-------------------------------------------------------------------------------------------------|
| No logs in Grafana                        | `kubectl -n monitoring logs ds/alloy` – push errors mean Loki is not reachable or not ready.    |
| `loki-0` stays `Pending`                  | The PVC is not bound – check `kubectl -n monitoring get pvc` and the `local-path` provisioner. |
| Loki fails with a schema config error     | `loki.schemaConfig` is missing or its `from` date is in the future.                            |
| Render fails: `more than zero replicas … monolithic and simple scalable` | `backend`, `read` and `write` replicas must be `0`.                           |
| Disk fills up                             | Retention only works with `compactor.retention_enabled: true`. Lower `retention_period` or grow the PVC. |
| `429` / `rate limit` errors in Alloy      | A pod logs too much – raise `loki.limits_config.ingestion_rate_mb` or fix the noisy app.        |
