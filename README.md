# caesarlabs

[![validate](https://github.com/juvradev/caesarlabs/actions/workflows/validate.yaml/badge.svg)](https://github.com/juvradev/caesarlabs/actions/workflows/validate.yaml)
[![security](https://github.com/juvradev/caesarlabs/actions/workflows/security.yaml/badge.svg)](https://github.com/juvradev/caesarlabs/actions/workflows/security.yaml)
[![Renovate](https://img.shields.io/badge/renovate-enabled-brightgreen?logo=renovatebot)](https://github.com/juvradev/caesarlabs/issues)

GitOps repository for my homelab. A single-node **k3s** cluster, fully managed by **Argo CD**,
with this repository as the **single source of truth**: if it is not in Git, it does not exist.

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
2. A pull request triggers the CI checks: `yamllint`, `kustomize build` + `kubeconform`, `promtool` checks and unit tests for the alert rules, a check of the Grafana dashboards, a check for public routes, `gitleaks` and a check that no plain Secret is committed.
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
├── docs/             # Installation, operation and decisions (start with docs/README.md)
└── scripts/          # Helper scripts for local use and CI
```

Each layer is one Argo CD Application, except `apps`, where every App has its own. Sync waves enforce the order
**infra-controllers → infra-configs → monitoring → apps**: a layer only starts once the
previous one is healthy.

**Install or move the whole cluster:** [`docs/install.md`](docs/install.md). All other topics:
[`docs/README.md`](docs/README.md).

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

## 🔐 Secrets

Secrets are stored in Git as **Sealed Secrets**: encrypted with the public sealing key, and
only the Sealed Secrets controller in the cluster can decrypt them.

```bash
# create a sealed secret (the plain value never touches the disk)
kubectl create secret generic <name> -n <namespace> --from-literal=<key>=<value> \
  --dry-run=client -o yaml \
  | kubeseal --cert infrastructure/controllers/sealed-secrets/sealing-key.crt --format yaml \
  > apps/<public|internal>/<app>/<name>.sealed.yaml
```

- Sealed files **must** end with `.sealed.yaml`.
- Plain `kind: Secret` files are rejected by pre-commit and CI.
- The private sealing key is **never** committed and is backed up outside this repository.

More details: [`docs/secrets.md`](docs/secrets.md)

---

## 🗺️ Roadmap

- [x] Repository setup (yamllint, pre-commit)
- [x] CI pipelines (validate & security)
- [x] Branch protection & Renovate
- [x] Let's Encrypt ClusterIssuers (staging & prod)
- [x] Traefik & cert-manager
- [x] Argo CD & Sealed Secrets (replacing Flux & SOPS)
- [x] kube-prometheus-stack
- [x] CloudNativePG for PostgreSQL databases
- [x] Loki & Alloy
- [x] Argo CD & Alertmanager notifications
- [x] Grafana dashboards for Argo CD, Traefik & cert-manager
- [x] Alert rule checks & unit tests, dashboard checks in CI
- [x] Server setup & Argo CD installation
- [x] First applications (podinfo, mental)
- [ ] Reinstall the whole cluster once from the documentation
- [ ] Own Grafana dashboards: Homelab Overview & Apps
- [ ] HSTS
- [x] Nightly database backups
- [ ] Copy of the backups outside the server
