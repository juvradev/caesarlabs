# Apps

Self-hosted applications live in `apps/`, one folder per App with its own namespace. They are
the `apps` layer (wave 3) and only start once infrastructure and monitoring are healthy.

| App       | Namespace | URL                                  | Purpose                      |
|-----------|-----------|--------------------------------------|------------------------------|
| `podinfo` | `podinfo` | `https://podinfo.lab.caesarlabs.org` | Smoke test for the platform  |

---

## podinfo

[podinfo](https://github.com/stefanprodan/podinfo) is a small Go web app made for testing
Kubernetes setups. It is the reference App: when it works, every layer works.

| Checks                             | How to see it                                             |
|------------------------------------|-----------------------------------------------------------|
| `apps` layer (wave 3)              | `kubectl get applications -n argocd` – `apps` is `Healthy` |
| Traefik + wildcard certificate     | `https://podinfo.lab.caesarlabs.org` opens without a warning (with `letsencrypt-prod`) |
| Security headers                   | `curl -sI https://podinfo.lab.caesarlabs.org` shows them   |
| Prometheus                         | Status → Targets: `serviceMonitor/podinfo/podinfo/0` is `UP` |
| Loki                               | Explore: `{namespace="podinfo"} \| json`                   |

podinfo can also break on purpose, which is useful to test alerts and dashboards:

```bash
curl -s https://podinfo.lab.caesarlabs.org/status/500   # returns HTTP 500
curl -s https://podinfo.lab.caesarlabs.org/delay/3      # answers after 3 seconds
```

---

## Adding an App

Copy the structure of `apps/podinfo/`:

```
apps/<app>/
├── kustomization.yaml   # namespace, IngressRoute, helmCharts
├── namespace.yaml       # Namespace named after the App
├── values.yaml          # Helm values
└── ingressroute.yaml    # Host <app>.lab.caesarlabs.org
```

Then list the folder in `apps/kustomization.yaml`. No new Argo CD Application is needed – the
`apps` layer picks it up.

### Checklist

- **Namespace** named after the App ([naming-convention.md](naming-convention.md)).
- **`skipTests: true`** in `helmCharts` if the chart ships Helm tests. Kustomize does not know
  Helm hooks and renders test Pods as plain manifests.
- **Resources:** a memory limit on every container. On a single node a memory leak must not
  take down the whole node. No CPU limit – it only throttles.
- **Security context**, as far as the image allows:

  ```yaml
  podSecurityContext:
    runAsNonRoot: true
    runAsUser: 1000          # needed if the image sets its user by name
    runAsGroup: 1000
    fsGroup: 1000            # makes mounted volumes writable
    seccompProfile:
      type: RuntimeDefault
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true   # only if the app writes to mounted volumes only
    capabilities:
      drop: ["ALL"]
  ```

  The value names differ per chart – check `helm show values`.
- **IngressRoute** on entry point `websecure` with `tls: {}` – the wildcard certificate and the
  security headers apply automatically ([certificates.md](certificates.md#traefik-ingressroute)).
  The service name must match the **rendered** Service (`kustomize build --enable-helm`).
- **Public or internal?** Apps are internal by default. To publish one, follow
  [public-access.md](public-access.md#checklist-publish-a-service).
- **ServiceMonitor** if the App exposes metrics – most charts ship one behind a value.
- **Secrets** as Sealed Secrets next to the App ([secrets.md](secrets.md)).
- **Persistent data:** a PVC on `local-path` lives on the node's disk only. There is no backup
  yet (see the README roadmap).

Before opening the PR:

```bash
./scripts/validate.sh
kustomize build --enable-helm apps/<app> | yq '.kind + " " + .metadata.name'
```

The second command shows what Argo CD will apply – look for unexpected resources (test Pods,
Jobs, extra Secrets).

---

## Troubleshooting

| Symptom                                       | Cause / fix                                                                                  |
|-----------------------------------------------|----------------------------------------------------------------------------------------------|
| Pod stuck in `CreateContainerConfigError`     | `runAsNonRoot` with an image whose user is set by name – set a numeric `runAsUser`.         |
| Pod crashes with `read-only file system`      | The App writes outside its volumes – mount an `emptyDir` there or drop `readOnlyRootFilesystem`. |
| URL returns `404`, Traefik logs `service not found` | The IngressRoute points to a Service that does not exist in the App's namespace.       |
| App is `OutOfSync` or Pods named `*-test-*` appear | Helm test Pods are rendered – add `skipTests: true`.                                     |
| App is `Synced` but nothing is deployed       | The folder is missing in `apps/kustomization.yaml`.                                          |
| Target missing in Prometheus                  | ServiceMonitor not enabled in `values.yaml`, or its port name does not match the Service.   |
