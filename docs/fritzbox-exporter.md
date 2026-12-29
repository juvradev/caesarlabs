# FRITZ!Box exporter

The [fritzbox_exporter](https://github.com/juvradev/fritzbox_exporter) is a self-written
Prometheus exporter. It reads internet throughput, connection state, WLAN clients and cable
signal quality (DOCSIS) from the FRITZ!Box via TR-064 and the web UI.

> **Switched off at the moment:** it is commented out in `monitoring/controllers/kustomization.yaml`, so
> its dashboard is empty and its alerts stay quiet. To turn it on, check the address in
> `FRITZBOX_URL` and remove the `#`.

| Property  | Value                                                       |
|-----------|-------------------------------------------------------------|
| Path      | `monitoring/controllers/fritzbox-exporter` (plain manifests) |
| Namespace | `monitoring`                                                |
| Image     | `ghcr.io/juvradev/fritzbox_exporter` (pinned release tag)    |
| Box       | `http://10.10.0.1:49000` (TR-064)                            |
| Scrape    | every 30s, timeout 10s (`ServiceMonitor`)                    |
| Dashboard | Grafana → **FRITZ!Box** (`uid: fritzbox`)                    |
| Alerts    | `monitoring/configs/alerts/fritzbox.yaml`                    |

Metrics, PromQL examples and the exporter's behaviour are documented in its
[README](https://github.com/juvradev/fritzbox_exporter#metrics).

---

## Manifests

| File                            | Purpose                                                                |
|---------------------------------|------------------------------------------------------------------------|
| `deployment.yaml`               | One replica, non-root, read-only root filesystem, no ServiceAccount token |
| `service.yaml`                  | Port `metrics` (9133), labelled for the `ServiceMonitor`               |
| `servicemonitor.yaml`           | Scrape every 30s                                                       |
| `networkpolicy.yaml`            | Only Prometheus may reach port 9133                                    |
| `fritzbox-exporter.sealed.yaml` | Password of the FRITZ!Box user (key `password`)                        |

Why these settings:

- **30s scrape interval:** every scrape queries the box live. The Prometheus default of 15s
  doubles the load on the box for values that hardly change faster.
- **`SCRAPE_TIMEOUT: 8s`:** below the `scrapeTimeout` of 10s, so the exporter answers before
  Prometheus gives up.
- **IP instead of `fritz.box`:** CoreDNS in the cluster cannot resolve `fritz.box`.
- **`runAsUser: 65532`:** the image sets its user by name (`nonroot`). With `runAsNonRoot`
  Kubernetes needs a numeric UID to verify it.
- **NetworkPolicy:** `/metrics` exposes SSID, firmware and model, and every request queries
  the box. k3s enforces NetworkPolicies with its embedded controller. Egress is not
  restricted, so the exporter can reach the box.
- **Username in the Deployment, password in the Sealed Secret:** the username is not a secret,
  and Git shows which user the exporter logs in with.

---

## Dashboard

`monitoring/configs/dashboards/fritzbox.json`, loaded by the Grafana sidecar
([dashboards.md](dashboards.md)).

| Part                     | Shows                                                                              |
|--------------------------|------------------------------------------------------------------------------------|
| Top row                  | Internet online for (red `Offline` during an outage), download, upload, WLAN clients, reconnects in the selected range |
| Connection               | Online / offline over time – outages show up as red gaps                           |
| Throughput               | Download above, upload mirrored below the axis                                     |
| WLAN                     | Clients per network over time and right now (SSID + band)                          |
| Details (collapsed)      | Model and firmware, box uptime, collector status and duration                      |

- **"Internet online for"** is `fritzbox_wan_connection_uptime_seconds * fritzbox_wan_connected`:
  `0` while offline, mapped to `Offline`. It replaces separate "connected" and "since" tiles.
- **Box uptime vs. connection uptime:** the connection uptime restarts on every reconnect, the
  box uptime only on a reboot. Equal values mean the last reconnect was a reboot.
- **No DOCSIS panels:** the box gets its internet over LAN 1 (`fritzbox_wan_info{access_type="Ethernet"}`),
  its cable modem is unused and `fritzbox_docsis_available` is `0`.
- **No max. bitrate line:** with an Ethernet WAN, `fritzbox_wan_max_bitrate_bits_per_second`
  reports `2500000` – the 2.5 GbE port, probably in kbit/s, not the tariff.

---

## Alerts

`PrometheusRule` `fritzbox`, routed to Telegram like every `warning`
([notifications.md](notifications.md#alert-rules)).

| Alert                      | Fires when                                                      | `for` |
|----------------------------|-----------------------------------------------------------------|-------|
| `FritzboxExporterDown`     | Prometheus cannot scrape the exporter                           | 5m    |
| `FritzboxUnreachable`      | The exporter runs, but the box does not answer TR-064           | 10m   |
| `FritzboxCollectorFailing` | One collector fails while the box is reachable                  | 15m   |
| `FritzboxReconnected`      | The internet connection is back for less than 15 minutes        | –     |

- **No "internet down" alert:** while the internet is down, Alertmanager cannot reach
  Telegram. `FritzboxReconnected` fires once the connection is back, so it is actually
  delivered – the message says how long ago. A reboot of the box fires it as well.
- **`and on() fritzbox_up == 1`:** when the box is unreachable, every collector fails at once.
  Without this, each collector would send its own alert next to `FritzboxUnreachable`.
- **15m for collectors:** the exporter pauses 5 minutes after a rejected login.
- **No DOCSIS alerts:** DOCSIS is unused here (see [Dashboard](#dashboard)), and thresholds
  should come from weeks of real values, not guesses.

---

## FRITZ!Box setup

1. **Enable TR-064:** *Home Network → Network → Network Settings → Home Network Sharing* →
   **"Allow access for applications"**.
2. **Create a user** `prometheus` under *System → FRITZ!Box Users* with the right
   **"FRITZ!Box settings"**. Never use the admin account. Store the password in the password
   manager.
3. Seal the password as Secret `fritzbox-exporter`, namespace `monitoring`, key `password`
   ([secrets.md](secrets.md#create-a-new-secret)).

---

## Updating the exporter

1. Tag a release `vX.Y.Z` in the exporter repository – its workflow builds the image tag
   `X.Y.Z`.
2. Renovate opens a PR here that bumps the image tag in `deployment.yaml`.

Never deploy `latest` or `main`: the image would change without a change in Git, and Renovate
only tracks version tags.

---

## Checking it

- Prometheus → Status → Targets: `serviceMonitor/monitoring/fritzbox-exporter/0` is `UP`.
- Query `fritzbox_up` → `1`, and `fritzbox_scrape_collector_success` → `1` for every collector.
- Prometheus → Alerts: the four `Fritzbox*` rules are listed and inactive.
- Grafana → Dashboards → **FRITZ!Box** shows data.

---

## Troubleshooting

| Symptom                                         | Cause / fix                                                                                          |
|-------------------------------------------------|------------------------------------------------------------------------------------------------------|
| No target in Prometheus                         | The `Service` lacks the label `app.kubernetes.io/name: fritzbox-exporter`, or its port is not named `metrics`. |
| Target `DOWN`, `context deadline exceeded`      | The NetworkPolicy blocks Prometheus – check the labels of the Prometheus pods (`app.kubernetes.io/name: prometheus`). |
| Pod never `Ready`, probes time out              | The NetworkPolicy blocks the kubelet probes – add an `ipBlock` rule for the node IP.                 |
| Pod stuck in `CreateContainerConfigError`       | Secret `fritzbox-exporter` missing (check the SealedSecret) or `runAsUser` removed.                  |
| `fritzbox_up 0`                                 | Box not reachable from the pod – check the IP in `FRITZBOX_URL` and that TR-064 is enabled.        |
| `fritzbox_scrape_collector_success{…} 0`, log mentions login | Wrong password or user lacks the "FRITZ!Box settings" right. The collector pauses 5 minutes after a rejected login. |
| `docsis` collector fails, others work           | Web UI login failed or the box is not a cable model – limit collectors with `FRITZBOX_COLLECTORS`. |
| Scrapes return `503`                            | More than 2 parallel `/metrics` requests – only Prometheus should scrape.                           |
| `FritzboxExporterDown` never fires although the target is down | The `job` label differs – check it under Status → Targets and adjust the rule. |
| Telegram message `FritzboxReconnected` without an outage | The box rebooted (firmware update) – compare box uptime in the dashboard. |
