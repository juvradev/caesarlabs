---
status: accepted
date: 2026-12-29
---

# One Argo CD Application per App, split into public and internal

The `apps` layer was a single Argo CD Application. With several websites planned, one broken App would block the sync of all others, and a folder removed by mistake would delete the App together with its database. [ADR 0001](0001-argocd-instead-of-flux.md) already left room for an ApplicationSet in `apps/`.

An ApplicationSet now creates one Application per folder in `apps/public/` and `apps/internal/`. The three infrastructure layers stay single Applications, because their order matters.

## Decisions

- **The folder shows the intention.** `apps/public/` holds Apps that are meant for the internet, `apps/internal/` those that never leave the home network. The folder alone publishes nothing: an App is only reachable from outside once one of its routes uses the `public` entry point.
- **The folder name is the App's name.** It names the Application, the namespace and the Helm release. It must be unique across both folders.
- **Git never deletes data.** `preserveResourcesOnDeletion: true` keeps an App's resources when its folder disappears. Databases and their namespaces also carry `Prune=false,Delete=false`.

## Consequences

- Moving an App between the two folders only changes the path of its Application. Nothing is redeployed.
- A new App only needs its folder. There is no list to maintain.
- Removing an App for good takes a manual step in the cluster ([apps.md](../apps.md#removing-an-app)).
- The `apps` layer counts as healthy once the Applications are created, not once every App is healthy. Nothing comes after this layer, so no order depends on it.

## Considered options

- **Keep one Application for all Apps.** Simpler, but one broken App blocks the others.
- **A flat `apps/` folder,** where only the route decides. The folder list would not show which Apps are meant for the internet.
