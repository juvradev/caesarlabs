# Directory structure

- `.github/` – GitHub Actions workflows with checks and Renovate configuration
- `apps/` – applications, one directory per app with its own namespace: `public/` for Apps meant for
  the internet, `internal/` for the home network only ([apps.md](apps.md))
- `charts/` – custom Helm charts, self-written only (charts pulled by Kustomize land in
  `<component>/charts/` and are gitignored)
- `clusters/` – Argo CD entry point per cluster: `<cluster>/root.yaml` (Root Application,
  applied by hand) and `<cluster>/layers/` (one file per layer, ordered by sync waves)
- `docs/` – documentation, ADRs in `docs/adr/`
- `infrastructure/` – cluster foundation: `controllers` (e.g. Argo CD, Traefik, cert-manager,
  Sealed Secrets, CloudNativePG) and `configs` (e.g. ClusterIssuers, IngressRoutes, the nightly
  [database backup](backup.md))
- `monitoring/` – observability stack: `controllers` (Prometheus, Grafana, Alertmanager, Loki,
  Alloy, FRITZ!Box exporter) and `configs` (dashboards and alerts)
- `server/` – setup script and configuration of the server below the cluster: k3s, SSH, firewall,
  updates. Applied by hand, not by Argo CD ([server.md](server.md))
- `scripts/` – helper scripts used locally and in CI (manifest validation, plain Secret check,
  public route check)
- `.gitignore` – files that are never tracked
- `.gitleaks.toml` – gitleaks config: default rules, `*.sealed.yaml` allowlisted
- `.pre-commit-config.yaml` – local checks that run before every commit (yamllint, gitleaks,
  plain Secret check)
- `.yamllint.yaml` – YAML linting rules shared by pre-commit and CI
- `CONTEXT.md` – glossary of the terms used in this repository
- `README.md` – project overview

## Layers and components

Every Component is one folder with a `kustomization.yaml`. Helm-based Components declare
their chart under `helmCharts:` and keep their values in `values.yaml` next to it.

| Layer (Application) | Sync wave | Path                         |
|---------------------|-----------|------------------------------|
| `infra-controllers` | 0         | `infrastructure/controllers` |
| `infra-configs`     | 1         | `infrastructure/configs`     |
| `monitoring`        | 2         | `monitoring/`                |
| `apps`              | 3         | `apps/public/*`, `apps/internal/*` |

`apps` is an ApplicationSet: it creates one Application per App instead of one for the whole layer
([ADR 0004](adr/0004-one-application-per-app.md)).

A layer's Application is only added once its folder exists – an Application pointing at a
missing path stays in an error state.

Every other layer path needs a `kustomization.yaml` at its top level that lists its subfolders
(e.g. `monitoring/kustomization.yaml` → `controllers`, `configs`). Without it Argo CD reads the
folder as plain manifests, does not look into subfolders and syncs an empty Application that
still shows `Healthy`.

CRDs that other layers depend on live in `infra-controllers`, e.g.
`prometheus-operator-crds`, so every Component can ship its own `ServiceMonitor`
([ADR 0003](adr/0003-prometheus-crds-in-infra-controllers.md)). The same goes for `cloudnative-pg`: it must
run before the `apps` layer, because Apps bring their own PostgreSQL database as a `Cluster`
resource (`postgresql.cnpg.io`).

**Exception – Argo CD:** the bootstrap applies `infrastructure/controllers/argocd` by hand before
any other CRD exists. Resources that extend Argo CD and need a CRD (Sealed Secrets,
`ServiceMonitor`) live in `infrastructure/configs/argocd-*` instead
([bootstrap.md](bootstrap.md#3-install-argo-cd)).
