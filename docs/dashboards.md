# Dashboards

Grafana dashboards are stored in Git as JSON and loaded automatically. Changes made in the
Grafana UI cannot be saved – Git stays the single source of truth.

| Dashboard                          | Source                                     | Docs                                               |
|------------------------------------|--------------------------------------------|----------------------------------------------------|
| **Argo CD** (`uid: argocd`)        | `monitoring/configs/dashboards/argocd.json` (upstream `v3.6.4`) | [Argo CD](#argo-cd)                   |
| **cert-manager** (`uid: cert-manager`) | `monitoring/configs/dashboards/cert-manager.json` (grafana.com 20842, rev. 3) | [Upstream dashboards](#upstream-dashboards) |
| **FRITZ!Box** (`uid: fritzbox`)    | `monitoring/configs/dashboards/fritzbox.json` | [fritzbox-exporter.md](fritzbox-exporter.md#dashboard) |
| **Traefik** (`uid: traefik`)       | `monitoring/configs/dashboards/traefik.json` (upstream `v3.8.0`) | [Upstream dashboards](#upstream-dashboards) |
| Kubernetes / Node / Prometheus / … | kube-prometheus-stack chart                | –                                                  |
| Loki / Logs, Loki / Operational    | Loki chart                                 | [logging.md](logging.md#grafana)                   |

---

## How Grafana finds them

kube-prometheus-stack runs a sidecar next to Grafana. It watches ConfigMaps with the label
`grafana_dashboard: "1"` in **all** namespaces (chart default `searchNamespace: ALL`) and loads
their JSON as dashboards. No Helm values are needed for new dashboards.

```
fritzbox.json ──configMapGenerator──► ConfigMap (label grafana_dashboard: "1") ──sidecar──► Grafana
```

Own dashboards live in `monitoring/configs/dashboards/`. Its `kustomization.yaml` turns every
JSON file into a ConfigMap:

```yaml
namespace: monitoring
generatorOptions:
  disableNameSuffixHash: true # stable name, the sidecar reloads on change anyway
  labels:
    grafana_dashboard: "1"
configMapGenerator:
  - name: dashboard-fritzbox
    files:
      - fritzbox.json
```

- **`configMapGenerator` instead of a hand-written ConfigMap:** the JSON stays a file of its
  own – exported from Grafana and pasted as is, with readable diffs.
- **`generatorOptions.labels`** gives every dashboard in the folder the sidecar label.
- **`disableNameSuffixHash`:** without it every change renames the ConfigMap. The sidecar
  notices the change of content on its own.

---

## Adding a dashboard

1. Build it in Grafana (cluster or [local stack](#building-without-the-cluster)).
2. Dashboard settings: set a fixed **`uid`** (e.g. `fritzbox`) so links stay stable, and a
   title.
3. Export → Export as JSON with **"Export for sharing externally" off**. With it on, Grafana
   replaces the datasource with `${DS_PROMETHEUS}` placeholders for the import dialog, which
   the sidecar cannot resolve.
4. Save it as `monitoring/configs/dashboards/<name>.json` and add an entry to
   `configMapGenerator`.
5. Check:

   ```bash
   kustomize build monitoring/configs | yq 'select(.kind == "ConfigMap") | .metadata.name + " " + .metadata.labels.grafana_dashboard'
   ./scripts/check-dashboards.sh
   ```

   `check-dashboards.sh` also runs as pre-commit hook and as CI job `dashboards`: every JSON
   file must parse and have a `uid`, and no `uid` may be used twice. It always checks the whole
   folder, because a duplicate involves a file that did not change.

Panels reference the datasource by uid: **`prometheus`** (set by kube-prometheus-stack) and
**`loki`** (set in `values.yaml`). A dashboard using these uids works in every environment
that provides them.

Dashboards shipped by a project or published on grafana.com are not rebuilt by hand – see
[Upstream dashboards](#upstream-dashboards).

**Changing a dashboard** works the same way: edit it in the UI, export it, replace the JSON,
open a PR. The UI refuses to save (`allowUiUpdates: false`).

**Query tips:**

- `rate(x[$__rate_interval])` instead of a fixed window: Grafana adapts it to the zoom level
  and the scrape interval. With a 30s interval, `[1m]` is too short for reliable values.
- `$__range` in instant queries counts over the selected time range, e.g.
  `resets(...[$__range])`.
- Info metrics (`*_info`, value always `1`) add labels to other metrics:
  `metric * on (index) group_left (ssid) fritzbox_wlan_info`.

---

## Building without the cluster

A throwaway stack on the laptop gives real data for building a dashboard. Keep it **outside
the repository** (e.g. `~/tmp/<name>-dash/`); `latest` is fine here because nothing is
deployed. Example for the FRITZ!Box exporter:

```yaml
# compose.yaml
services:
  exporter:
    image: ghcr.io/juvradev/fritzbox_exporter:1.0.0
    environment:
      FRITZBOX_URL: http://10.10.0.1:49000
      FRITZBOX_USERNAME: prometheus
      FRITZBOX_PASSWORD: ${FRITZBOX_PASSWORD}
  prometheus:
    image: prom/prometheus:latest
    volumes: ["./prometheus.yml:/etc/prometheus/prometheus.yml:ro"]
  grafana:
    image: grafana/grafana:latest
    ports: ["3000:3000"]
    environment:
      GF_AUTH_ANONYMOUS_ENABLED: "true"
      GF_AUTH_ANONYMOUS_ORG_ROLE: Admin
    volumes: ["./datasource.yaml:/etc/grafana/provisioning/datasources/datasource.yaml:ro"]
```

```yaml
# prometheus.yml – same intervals as in the cluster
global:
  scrape_interval: 30s
  scrape_timeout: 10s
scrape_configs:
  - job_name: fritzbox-exporter
    static_configs:
      - targets: ["exporter:9133"]
```

```yaml
# datasource.yaml
apiVersion: 1
datasources:
  - name: Prometheus
    type: prometheus
    uid: prometheus # same uid as in kube-prometheus-stack
    url: http://prometheus:9090
    isDefault: true
```

The uid `prometheus` is the important part: the exported JSON then works in the cluster
without changes.

```bash
 read -s "FRITZBOX_PASSWORD?FRITZ password: " && export FRITZBOX_PASSWORD && docker compose up -d
```

Grafana runs at `http://localhost:3000`. Afterwards: `docker compose down` and
`unset FRITZBOX_PASSWORD`.

- In zsh, `!` triggers history expansion even inside double quotes – keep it out of the prompt.
- The exporter image is distroless (no shell, no `wget`). To test from inside the stack, use the
  Prometheus container: `docker compose exec prometheus wget -qO- http://exporter:9133/metrics`.
- With Colima: `colima start` first. If pulls fail with `lookup … on 192.168.5.1:53: no such host`,
  the VM's DNS forwarding is stuck – `colima restart`, or `colima start --dns 10.10.0.1`.

---

## Upstream dashboards

Dashboards for third-party components are taken from upstream instead of built by hand. They
are downloaded pinned to a version and adjusted with `jq`, so every change is reproducible from
the command in this table:

| Dashboard    | Source                                                                 | Pinned to          |
|--------------|------------------------------------------------------------------------|--------------------|
| Argo CD      | `argoproj/argo-cd` – `examples/dashboard.json`                         | tag `v3.6.4`       |
| Traefik      | `traefik/traefik` – `contrib/grafana/traefik-kubernetes.json`          | tag `v3.8.0`       |
| cert-manager | grafana.com [20842](https://grafana.com/grafana/dashboards/20842) (community, chrede88) | revision `3` |

```bash
curl -sfL https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.4/examples/dashboard.json \
  | jq '.uid = "argocd" | .title = "Argo CD"
        | (.templating.list[] | select(.name == "namespace").current) = {"text": "argocd", "value": "argocd"}' \
  > monitoring/configs/dashboards/argocd.json
```

```bash
curl -sfL https://raw.githubusercontent.com/traefik/traefik/v3.8.0/contrib/grafana/traefik-kubernetes.json \
  | jq '.uid = "traefik" | .title = "Traefik"' \
  > monitoring/configs/dashboards/traefik.json
```

```bash
curl -sfL https://grafana.com/api/dashboards/20842/revisions/3/download \
  | jq '.uid = "cert-manager" | .title = "cert-manager"
        | (.templating.list[] | select(.name == "cluster")) |= (.allValue = ".*" | .hide = 2)' \
  > monitoring/configs/dashboards/cert-manager.json
```

- **Pinned tag / revision, not `master` or the latest revision:** metric names change between
  releases. Argo CD and Traefik are pinned to the `appVersion` of their chart. On a chart
  upgrade, run the command again with the new version – a deliberate step with a reviewable
  diff.
- **Fixed `uid`:** upstream uids are random (`LCAgc9rWz`), a readable one keeps links stable.
- **Datasource:** a dashboard works as it is if it selects the datasource through a template
  variable – `$datasource` (Argo CD, cert-manager) or a variable that happens to be named
  `DS_PROMETHEUS` (Traefik). A `${DS_PROMETHEUS}` **without** such a variable is an import
  placeholder: replace it with the uid `prometheus`. Check with
  `jq '.templating.list[] | select(.type == "datasource") | .name' <file>`.
- **Size:** ConfigMaps hold up to 1 MiB, and Argo CD's client-side apply stores the whole
  object in an annotation (about 256 KB). The largest file, `argocd.json`, has about 110 KB.

**Why these sources:**

- **Traefik:** the project ships `traefik.json` (standalone) and `traefik-kubernetes.json`.
  The Kubernetes variant groups by Kubernetes services. It needs the `service` and `entrypoint`
  labels on the metrics – on by default in Traefik v3 (`addServicesLabels`,
  `addEntryPointsLabels` are not set in `values.yaml`).
- **cert-manager:** the project ships no dashboard. `cert-manager-mixin` only contains a
  Jsonnet template that needs rendering, and grafana.com 11001 (2019) shows Deployments rather
  than certificates. 20842 shows certificates, expiry, renewals and ACME requests.
- **cert-manager `cluster` variable:** 20842 is built for several clusters and filters every
  query on `cluster=~"$cluster"`. This Prometheus sets no `cluster` label, so the variable has
  no values. `allValue: ".*"` makes "All" match series without the label, `hide: 2` hides the
  useless variable.
- **cert-manager `exported_namespace`:** the dashboard filters on it, which matches this setup:
  the chart's `ServiceMonitor` keeps `honorLabels: false`, so the certificate's namespace label
  is renamed to `exported_namespace`.

Check after a sync:

- **Traefik:** *Most requested services* lists the IngressRoutes (Argo CD, Grafana, podinfo).
- **cert-manager:** *Valid Certificates* is at least 1 (`wildcard-lab`), *Time to Expiration*
  shows the days until the wildcard certificate expires.

---

## Argo CD

Argo CD exposes Prometheus metrics from four components. The chart only creates the metrics
**Services**; the `ServiceMonitor` that scrapes them is written by hand:

| Part                     | Where                                                   |
|--------------------------|---------------------------------------------------------|
| Metrics Services         | `metrics.enabled: true` in `infrastructure/controllers/argocd/values.yaml` |
| `ServiceMonitor argocd`  | `infrastructure/configs/argocd-metrics/servicemonitor.yaml` |
| Dashboard                | `monitoring/configs/dashboards/argocd.json`             |

| Service (= Prometheus `job`)               | Component                  | Port |
|--------------------------------------------|----------------------------|------|
| `argocd-application-controller-metrics`    | Sync, health, reconciling  | 8082 |
| `argocd-applicationset-controller-metrics` | ApplicationSets            | 8080 |
| `argocd-server-metrics`                    | API / UI requests          | 8083 |
| `argocd-repo-server-metrics`               | Git and manifest rendering | 8084 |

- **Why not `serviceMonitor.enabled` in the chart:** the bootstrap applies
  `infrastructure/controllers/argocd` by hand before the `ServiceMonitor` CRD exists
  ([bootstrap.md](bootstrap.md#3-install-argo-cd)) – `kubectl apply` would fail with
  `no matches for kind "ServiceMonitor"`. Same exception as for its Sealed Secrets: everything
  that extends Argo CD and needs a CRD lives in `infrastructure/configs/argocd-*` (wave 1).
- **One `ServiceMonitor` for all four:** Prometheus creates one job per Service, named after the
  Service. The dashboard filters on exactly these names (`job="argocd-server-metrics"`), so the
  `ServiceMonitor` must not set a `jobLabel`.
- **`matchExpressions` on `app.kubernetes.io/name`:** selects only the metrics Services. The
  regular `argocd-server` Service carries the same `part-of: argocd` label but has no
  `http-metrics` port.
- **The notifications controller** has metrics too, but the dashboard does not use them, so
  they stay off.

Failed syncs and degraded Applications are already reported by
[Argo CD notifications](notifications.md#argo-cd). The Prometheus alerts `ArgoCdAppOutOfSync`
and `ArgoCdAppNotHealthy` use these metrics for states that last too long
([Alert rules](notifications.md#alert-rules)).

Check after a sync:

```bash
kubectl -n argocd get svc -l 'app.kubernetes.io/name in (argocd-metrics,argocd-server-metrics,argocd-repo-server-metrics)'
kubectl -n argocd get servicemonitor argocd
```

Then in Prometheus *Status → Targets*: four `argocd-*-metrics` jobs, all `UP`. In Grafana the
"Argo CD" dashboard shows the number of Applications under *Overview*.

---

## Troubleshooting

| Symptom                                    | Cause / fix                                                                                     |
|--------------------------------------------|-------------------------------------------------------------------------------------------------|
| Dashboard missing in Grafana               | ConfigMap lacks the label `grafana_dashboard: "1"`, or the file is not listed in `configMapGenerator`. Check `kubectl -n monitoring logs deploy/kube-prometheus-stack-grafana -c grafana-sc-dashboard`. |
| Panels show `Datasource ${DS_PROMETHEUS} was not found` | Exported with "Export for sharing externally" on – export again with it off.            |
| Panels show `Datasource … was not found` (a uid) | The JSON references a datasource uid other than `prometheus` / `loki`.                    |
| "Cannot save provisioned dashboard"        | Expected: change it in Git (export, replace the JSON).                                          |
| Argo CD dashboard empty                    | Variable *namespace* is not `argocd`, or the targets are down (Prometheus *Status → Targets*). A missing job usually means `metrics.enabled` is missing for that component. |
| Argo CD panels show data, but some stay empty | A `jobLabel` in the `ServiceMonitor`, or a dashboard from another version than the running Argo CD. |
| cert-manager dashboard empty               | The `cluster` variable lost `allValue: ".*"` (e.g. after a new download without the `jq` step). |
| Traefik: no services listed                | `addServicesLabels` was set to `false` in `infrastructure/controllers/traefik/values.yaml`. |
| Two dashboards with the same title          | Two JSON files share a title in the same folder – rename one. A shared `uid` is caught by `check-dashboards.sh`. |
| `check-dashboards.sh`: `uid used more than once` | A copied or re-downloaded dashboard kept its `uid` – set its own with `jq '.uid = "<name>"'`. |
