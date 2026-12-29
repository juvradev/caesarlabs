# Naming conventions
### Naming conventions for pull-requests

- `feat/` - new component or app
- `fix/` - fixing a problem
- `chore/` - cleanup, versioning and maintainance
- `ci/` - changes for github action workflow
- `docs/` - documentation only
- `refactor/` - rebuild  configurations without cluster changes
- `renovate/` - uses renovate automatically

### Naming conventions for files and namespaces

- Sealed Secrets end with `.sealed.yaml`, named after the Secret
  (e.g. `cloudflare-api-token.sealed.yaml`).
- One namespace per Component, named after it (e.g. `traefik`, `cert-manager`, `argocd`).
  **Exceptions:**
  - The Sealed Secrets controller runs in `kube-system` as a system component
    (see [ADR 0002](adr/0002-sealed-secrets-instead-of-sops.md)).
  - `cloudnative-pg` runs in `cnpg-system`, its upstream default. NetworkPolicies of Apps with a
    database allow traffic from exactly this namespace.
- An App has **one name**: its folder, namespace and Helm release are called the same
  (e.g. `mental`). It must be unique across `apps/public/` and `apps/internal/`.
- Helm values always live in `values.yaml` next to the Component's `kustomization.yaml`.
