# caesarlabs

[![validate](https://github.com/juvradev/caesarlabs/actions/workflows/validate.yaml/badge.svg)](https://github.com/juvradev/caesarlabs/actions/workflows/validate.yaml)
[![security](https://github.com/juvradev/caesarlabs/actions/workflows/security.yaml/badge.svg)](https://github.com/juvradev/caesarlabs/actions/workflows/security.yaml)
[![Renovate](https://img.shields.io/badge/renovate-enabled-brightgreen?logo=renovatebot)](https://github.com/juvradev/caesarlabs/issues)

My homelab as code: a single-node **k3s** cluster for internal services and websites, managed by
**Argo CD**. This repository is the **single source of truth**. Every change goes through a pull
request, and the whole cluster can be rebuilt from it.

➡️ **[Install or move the cluster](docs/install.md)** · **[All documentation](docs/README.md)**

---

## 🖥️ What runs here

| Service   | Purpose                                                | Reachable from                 |
|-----------|--------------------------------------------------------|--------------------------------|
| `mental`  | Website with its own database                          | Home network, public later     |
| Grafana   | Metrics from Prometheus, logs from Loki                | Home network                   |
| Argo CD   | Deploys everything in this repository                  | Home network                   |
| `podinfo` | Smoke test for the platform                            | Home network                   |

Problems are reported to Telegram ([notifications](docs/notifications.md)).

- **Hardware:** one server with 4 cores and 16 GB of memory, running Rocky Linux.
- **Internal by default:** a service is only public if its route says so, and CI checks that. On the
  road, internal services are reached through a VPN ([public access](docs/public-access.md)).
- **Not in Git, on purpose:** the contents of the databases, which are
  [backed up every night](docs/backup.md), and the private key for the
  [secrets](docs/secrets.md). Everything secret in Git is encrypted.

---

## ✨ Tech stack

| Area               | Tool                                                      |
|--------------------|-----------------------------------------------------------|
| Kubernetes         | [k3s](https://k3s.io)                                     |
| GitOps / CD        | [Argo CD](https://argo-cd.readthedocs.io)                 |
| Packaging          | [Helm](https://helm.sh) + [Kustomize](https://kustomize.io) |
| Ingress            | [Traefik](https://traefik.io)                             |
| Certificates       | [cert-manager](https://cert-manager.io) + Let's Encrypt (DNS-01 via Cloudflare) |
| Secrets            | [Sealed Secrets](https://github.com/bitnami-labs/sealed-secrets) |
| Databases          | [CloudNativePG](https://cloudnative-pg.io) (PostgreSQL) |
| Metrics & alerting | Prometheus, Alertmanager, Grafana (kube-prometheus-stack) |
| Logging            | Loki + Grafana Alloy                                      |
| Home network       | [fritzbox_exporter](https://github.com/juvradev/fritzbox_exporter) (self-written, switched off at the moment) |
| CI                 | GitHub Actions                                            |
| Dependency updates | [Renovate](https://docs.renovatebot.com)                  |
| Container images   | GitHub Container Registry (GHCR)                          |

---

## 🔁 How it works

```mermaid
flowchart LR
    dev[Feature branch] -->|pull request| ci[GitHub Actions<br/>lint · validate · security]
    ci -->|all checks green| main[(main)]
    renovate[Renovate] -->|update PRs| ci
    main -->|pulls & reconciles| argo[Argo CD in k3s]
    argo --> ctrl[infra-controllers]
    ctrl --> cfg[infra-configs]
    cfg --> mon[monitoring]
    mon --> apps[apps]
```

1. Every change starts on a short-lived branch (`feat/…`, `fix/…`, `chore/…`).
2. A pull request triggers the [CI checks](docs/workflows.md#5-ci-checks): manifests, alert rules, dashboards, public routes and secrets.
3. After a squash merge into `main`, Argo CD applies the change to the cluster.
4. Rollbacks are done with `git revert`, never with manual `kubectl` changes.

---

## 📁 Repository structure

```
├── .github/          # CI workflows & Renovate config
├── clusters/         # Argo CD entry point per cluster (root + layer Applications)
├── infrastructure/   # Argo CD, Traefik, cert-manager, Sealed Secrets, CloudNativePG, ClusterIssuers
├── monitoring/       # Prometheus, Grafana, Loki, Alloy, FRITZ!Box exporter, dashboards, alerts
├── apps/             # Applications: public/ and internal/ (one namespace per app)
├── server/           # Setup script & config of the server: k3s, SSH, firewall, updates (applied by hand)
├── docs/             # Installation, operation and decisions
└── scripts/          # Helper scripts for local use and CI
```

Each layer is one Argo CD Application, except `apps`, where every App has its own. Sync waves enforce the order
**infra-controllers → infra-configs → monitoring → apps**: a layer only starts once the
previous one is healthy.

---

## 🛠️ Local setup

**Required tools**

```bash
brew install git gh kubectl helm kustomize argocd kubeseal yq jq yamllint kubeconform gitleaks pre-commit prometheus
```

`prometheus` is only needed for `promtool`, which the pre-commit hooks use to check and unit-test
the alert rules. `jq` checks the Grafana dashboards.

**Enable pre-commit hooks** (once per clone)

```bash
pre-commit install
```

**Validate manifests locally**

```bash
./scripts/validate.sh
```

---

## 🗺️ Roadmap

- [ ] Reinstall the whole cluster once from the documentation
- [ ] Copy of the backups outside the server
- [ ] Publish the first website
- [ ] HSTS
- [ ] Own Grafana dashboards: Homelab Overview & Apps
