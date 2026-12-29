# Apps

Self-hosted applications live in `apps/`, one folder per App with its own namespace. They are
the `apps` layer (wave 3) and only start once infrastructure and monitoring are healthy.

| Folder           | For Apps that …                                      |
|------------------|------------------------------------------------------|
| `apps/public/`   | are meant for the internet, now or later             |
| `apps/internal/` | are only for the home network                        |

The folder alone publishes nothing. An App is only reachable from outside once one of its routes
uses the `public` entry point ([public-access.md](public-access.md)).

| App       | Folder     | Namespace | URL                                  | Purpose                      |
|-----------|------------|-----------|--------------------------------------|------------------------------|
| `mental`  | `public`   | `mental`  | `https://mental.lab.caesarlabs.org`  | Mental Core website, still internal |
| `podinfo` | `internal` | `podinfo` | `https://podinfo.lab.caesarlabs.org` | Smoke test for the platform  |

An ApplicationSet (`clusters/caesarlabs/layers/apps.yaml`) creates one Argo CD Application per
folder and names it after the folder. A broken App does not block the others. Reasons:
[ADR 0004](adr/0004-one-application-per-app.md).

---

## mental

The Mental Core website. "23" is a synonym for "mental", so the chart and the images are still
called `23-website`.

- **Private for now:** `instance: private` in `values.yaml`, reachable only from the home network.
- **Database:** its own PostgreSQL database `mental-db`, run by CloudNativePG. Argo CD never
  deletes it (`Prune=false,Delete=false`).
- **Secret:** `site-app` holds the SoundCloud credentials ([secrets.md](secrets.md#secret-inventory)).
- **After a start with an empty database,** connect SoundCloud again in the admin area. The token
  is stored in the database, not in Git.
- **Server address:** `networkPolicy.kubeAPIServer.cidrs` in `values.yaml` contains the server's
  IP. Change it when the server gets a new one, otherwise PostgreSQL cannot reach the Kubernetes API.

---

## podinfo

[podinfo](https://github.com/stefanprodan/podinfo) is a small Go web app made for testing
Kubernetes setups. It is the reference App: when it works, every layer works.

| Checks                             | How to see it                                             |
|------------------------------------|-----------------------------------------------------------|
| `apps` layer (wave 3)              | `kubectl get applications -n argocd` – `podinfo` is `Healthy` |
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

Copy the structure of `apps/internal/podinfo/`:

```
apps/<public|internal>/<app>/
├── kustomization.yaml   # namespace, IngressRoute, helmCharts
├── namespace.yaml       # Namespace named after the App
├── values.yaml          # Helm values
└── ingressroute.yaml    # Host <app>.lab.caesarlabs.org
```

That is all: the ApplicationSet finds the folder and creates the Application within a few minutes
after the merge. The folder name must be unique across `public` and `internal`.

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
- **Public or internal?** Pick the folder by what the App is meant for. Its routes stay internal
  until you publish it with [public-access.md](public-access.md#checklist-publish-a-service). CI
  rejects public routes in `apps/internal/`.
- **ServiceMonitor** if the App exposes metrics – most charts ship one behind a value.
- **Secrets** as Sealed Secrets next to the App ([secrets.md](secrets.md)).
- **Database:** one PostgreSQL database per App, as a `Cluster` resource of CloudNativePG. Add the
  annotation `argocd.argoproj.io/sync-options: Prune=false,Delete=false` to the `Cluster` **and**
  to the namespace, as in `apps/public/mental/`.
- **Persistent data:** a PVC on `local-path` lives on the node's disk only, in
  `/srv/caesarlabs/volumes` ([server.md](server.md#k3s-configuration)). There is no backup
  yet (see the README roadmap).

Before opening the PR:

```bash
./scripts/validate.sh
kustomize build --enable-helm apps/<public|internal>/<app> | yq '.kind + " " + .metadata.name'
```

The second command shows what Argo CD will apply – look for unexpected resources (test Pods,
Jobs, extra Secrets).

---

## Removing an App

Deleting the folder removes only the Application. Everything it deployed keeps running, so a wrong
merge does not cost any data. To remove an App for good:

1. Delete its folder → PR → merge.
2. Check what is left, and save the data you still need:

   ```bash
   kubectl -n <app> get all,pvc,secret
   ```

3. Delete the namespace. ⚠️ This also deletes the database and all volumes:

   ```bash
   kubectl delete namespace <app>
   ```

---

## Troubleshooting

| Symptom                                       | Cause / fix                                                                                  |
|-----------------------------------------------|----------------------------------------------------------------------------------------------|
| Pod stuck in `CreateContainerConfigError`     | `runAsNonRoot` with an image whose user is set by name – set a numeric `runAsUser`.         |
| Pod crashes with `read-only file system`      | The App writes outside its volumes – mount an `emptyDir` there or drop `readOnlyRootFilesystem`. |
| URL returns `404`, Traefik logs `service not found` | The IngressRoute points to a Service that does not exist in the App's namespace.       |
| App is `OutOfSync` or Pods named `*-test-*` appear | Helm test Pods are rendered – add `skipTests: true`.                                     |
| No Application appears for a new App          | The folder is not directly below `apps/public/` or `apps/internal/`, or the change is not on `main` yet. Check `kubectl -n argocd describe applicationset apps`. |
| Target missing in Prometheus                  | ServiceMonitor not enabled in `values.yaml`, or its port name does not match the Service.   |
