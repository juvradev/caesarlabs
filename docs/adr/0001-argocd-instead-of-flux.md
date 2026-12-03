---
status: accepted
date: 2026-12-03
---

# Argo CD instead of Flux

The repository was originally prepared for Flux (HelmRelease, Flux Kustomizations with `dependsOn`, SOPS decryption in the Flux Kustomization). Before the first bootstrap we switched to Argo CD, because its web UI makes sync state, resource trees and diffs visible, which helps a learning project, and because Argo CD is more common in the job market. Switching was cheap: no cluster had been bootstrapped yet and `clusters/` did not exist.

The folder structure is kept on purpose. Everything Flux-specific is mapped onto Argo CD concepts instead of reorganising the repository.

## Consequences

- **Layers become Applications.** Each Layer is one Argo CD Application under `clusters/caesarlabs/layers/`, deployed by a Root Application (app of apps). Sync waves replace `dependsOn`. This requires a custom health check for `argoproj.io/Application` in the Argo CD config, otherwise the next wave does not wait for the previous Layer to become healthy.
- **Helm charts are rendered by Kustomize.** Every Component keeps its own folder, with the chart declared under `helmCharts:` in `kustomization.yaml` and its values in `values.yaml`. HelmRelease and HelmRepository files are removed. Argo CD needs `kustomize.buildOptions: --enable-helm`. Argo CD only ever runs `helm template`, never `helm install`, so Helm hooks and `helm list` behave differently from Flux.
- **CI validates rendered charts.** `kustomize build --enable-helm` plus kubeconform checks the real chart output, so the separate HelmRelease values check (`check-helm-values.sh`) is removed. Flux CRD schemas are no longer needed.
- **Renovate** drops the `flux` manager. The `kustomize` manager picks up `helmCharts:` versions.
- **Argo CD manages itself.** It is installed once by hand from the same Component (`kustomize build --enable-helm infrastructure/controllers/argocd | kubectl apply --server-side -f -`), then manages itself from `infrastructure/controllers/argocd/`. No Helm release is left behind that could drift from Git. Because Argo CD never writes to Git, the bootstrap no longer needs a personal access token or a ruleset bypass.
- **Sync policy** is automated with `prune` and `selfHeal`, so Git stays the only source of truth. Argo CD's default is manual sync.
- **Secrets** can no longer rely on Flux's built-in SOPS decryption, see [ADR 0002](0002-sealed-secrets-instead-of-sops.md).

## Considered options

- **Keep Flux.** Already prepared, but has no built-in UI.
- **One Application per Component via an ApplicationSet.** Gives finer views in the UI, but makes ordering between Layers harder. This may come back later for `apps/`.
- **Multi-source Applications (chart + values from Git).** This is the pattern shown in the Argo CD docs, but it moves the chart definition out of the Component's folder into `clusters/`.
