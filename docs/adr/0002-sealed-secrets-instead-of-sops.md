---
status: accepted
date: 2026-12-03
---

# Sealed Secrets instead of SOPS

With the move to Argo CD ([ADR 0001](0001-argocd-instead-of-flux.md)), SOPS secrets can no longer be decrypted by the GitOps tool itself. Argo CD has no built-in SOPS support. We replaced SOPS + age with Sealed Secrets: it is the common choice alongside Argo CD and works without any repo-server plugin.

## Decisions

- **Own Sealing key.** The key pair is generated offline before the Cluster exists and backed up in the password manager. Before the controller starts, it is loaded into the Cluster as a Secret with the label `sealedsecrets.bitnami.com/sealed-secrets-key=active`. This makes it possible to seal secrets before December with `kubeseal --cert`, and a cluster rebuild can decrypt all existing Sealed Secrets.
- **Strict scope.** Every Sealed Secret is bound to its name and namespace.
- **Controller in `kube-system`.** It is treated as a system resource, which is a deliberate exception to the one-namespace-per-component rule.
- **Naming and checks.** Sealed Secrets are named `*.sealed.yaml`. A check in pre-commit and CI fails on any Plain Secret (`kind: Secret`) in tracked files. gitleaks stays as a second safety net.

## Consequences

- `.sops.yaml`, the `*.sops.yaml` files, `check-sops-encrypted.sh` and the SOPS pre-commit hook and CI job are removed.
- Existing secrets (Cloudflare API token, Traefik dashboard auth) are re-created as Sealed Secrets.
- Losing the private Sealing key means all Sealed Secrets have to be re-created from their source values, so the password manager backup is mandatory.
- Editing a secret means re-sealing it from its plain value. There is no in-place edit like `sops edit`.

## Considered options

- **KSOPS** (SOPS as a Kustomize plugin in the Argo CD repo-server). It keeps all existing SOPS work, but needs a customised repo-server and alpha plugins.
- **External Secrets Operator** with an external store. Too much extra infrastructure for a single-node homelab at this stage.
