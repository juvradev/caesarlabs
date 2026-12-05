# Dashboards

Grafana dashboards are stored in Git as JSON and loaded automatically. Changes made in the
Grafana UI cannot be saved – Git stays the single source of truth.

| Dashboard                          | Source                                     | Docs                                               |
|------------------------------------|--------------------------------------------|----------------------------------------------------|
| **FRITZ!Box** (`uid: fritzbox`)    | `monitoring/configs/dashboards/fritzbox.json` | [fritzbox-exporter.md](fritzbox-exporter.md#dashboard) |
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
   replaces the datasource with `${DS_PROMETHEUS}` placeholders, which the sidecar cannot
   resolve.
4. Save it as `monitoring/configs/dashboards/<name>.json` and add an entry to
   `configMapGenerator`.
5. Check:

   ```bash
   kustomize build monitoring/configs | yq 'select(.kind == "ConfigMap") | .metadata.name + " " + .metadata.labels.grafana_dashboard'
   ```

Panels reference the datasource by uid: **`prometheus`** (set by kube-prometheus-stack) and
**`loki`** (set in `values.yaml`). A dashboard using these uids works in every environment
that provides them.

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

## Troubleshooting

| Symptom                                    | Cause / fix                                                                                     |
|--------------------------------------------|-------------------------------------------------------------------------------------------------|
| Dashboard missing in Grafana               | ConfigMap lacks the label `grafana_dashboard: "1"`, or the file is not listed in `configMapGenerator`. Check `kubectl -n monitoring logs deploy/kube-prometheus-stack-grafana -c grafana-sc-dashboard`. |
| Panels show `Datasource ${DS_PROMETHEUS} was not found` | Exported with "Export for sharing externally" on – export again with it off.            |
| Panels show `Datasource … was not found` (a uid) | The JSON references a datasource uid other than `prometheus` / `loki`.                    |
| "Cannot save provisioned dashboard"        | Expected: change it in Git (export, replace the JSON).                                          |
| Two dashboards with the same title          | Two JSON files share a `uid` or a title in the same folder – give each its own `uid`.          |
