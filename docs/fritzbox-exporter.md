# FRITZ!Box exporter

The [fritzbox_exporter](https://github.com/juvradev/fritzbox_exporter) is a self-written
Prometheus exporter. It reads internet throughput, connection state, WLAN clients and cable
signal quality (DOCSIS) from the FRITZ!Box via TR-064 and the web UI.

| Property  | Value                                                       |
|-----------|-------------------------------------------------------------|
| Path      | `monitoring/controllers/fritzbox-exporter` (plain manifests) |
| Namespace | `monitoring`                                                |
| Image     | `ghcr.io/juvradev/fritzbox_exporter` (pinned release tag)    |
| Box       | `http://10.10.0.1:49000` (TR-064)                            |
| Scrape    | every 30s, timeout 10s (`ServiceMonitor`)                    |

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
