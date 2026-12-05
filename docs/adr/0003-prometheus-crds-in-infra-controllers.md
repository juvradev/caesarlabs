---
status: accepted
date: 2026-12-05
---

# Prometheus Operator CRDs in the infra-controllers layer

cert-manager, Traefik and Sealed Secrets run in `infra-controllers` (sync wave 0) and ship a
`ServiceMonitor` through their charts. kube-prometheus-stack runs in `monitoring` (sync wave 2)
and would normally bring the Prometheus Operator CRDs with it. On a fresh cluster, wave 0 would
then contain `ServiceMonitor` objects whose type does not exist yet: the sync fails,
`infra-controllers` never becomes healthy and no later layer ever starts.

We install the CRDs as their own Component, `infrastructure/controllers/prometheus-operator-crds`
(chart `prometheus-operator-crds`), in wave 0. kube-prometheus-stack sets `crds.enabled: false`.

## Consequences

- Every Component can ship a `ServiceMonitor` or `PrometheusRule` in its own layer, without
  waiting for the monitoring layer.
- `monitoring/controllers` and `monitoring/configs` share one Application: the CRDs for
  `PrometheusRule` and friends already exist when the layer syncs.
- Argo CD applies CRD changes on every chart update. Helm alone never upgrades CRDs.
- The two charts must stay on the same Prometheus Operator version. Renovate groups them into
  one PR (`prometheus-operator`).
- Removing the CRDs Component from Git would prune the CRDs and with them every
  `ServiceMonitor`, `PrometheusRule` and the `Prometheus` object itself.

## Considered options

- **CRDs from kube-prometheus-stack, ServiceMonitors in the monitoring layer.** Keeps one chart,
  but moves each Component's scrape config away from the Component it belongs to.
- **`SkipDryRunOnMissingResource=true`.** Only skips the dry run – the apply still fails until
  the CRDs exist, so wave 0 still blocks.
