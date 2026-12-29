# Public access

How a service becomes reachable from the internet, which services must never be, and what
prevents it. The rule: **everything is internal unless its route lists the `public` entry point.**

---

## How it works

```
Internet ──► router WAN :443 ──► server :8444 ──► Traefik entry point "public"    ──► public Apps only
Home network ──────────────────► server :443  ──► Traefik entry point "websecure" ──► internal services
```

The router forwards **one** port, and it ends at an entry point that knows only public routes.
A request from outside for `argocd.lab.caesarlabs.org` gets a `404`, even if the attacker knows
the hostname and sends it to the public IP.

| Entry point | Port on the server | Reachable from | Hostnames                | Middlewares                        |
|-------------|--------------------|----------------|--------------------------|------------------------------------|
| `websecure` | `443`              | Home network   | `*.lab.caesarlabs.org`   | `security-headers`                 |
| `public`    | `8444`             | Internet       | `<app>.caesarlabs.org`   | `security-headers`, `rate-limit`   |

---

## What may be public

| Service                                    | Public?   | Why                                                             |
|--------------------------------------------|-----------|-----------------------------------------------------------------|
| Websites made for everyone                 | Yes       | After the [checklist](#checklist-publish-a-service)             |
| `mental`                                   | Not yet   | Runs as `instance: private` until its go-live conditions are met |
| podinfo                                    | No        | Smoke test for the home network, lives in `apps/internal/`      |
| Argo CD                                    | **Never** | Controls the whole cluster                                      |
| Grafana, Prometheus, Alertmanager          | **Never** | Show internals: hosts, versions, logs                           |
| Traefik dashboard                          | **Never** | Lists every route and service                                   |
| Databases                                  | **Never** | Only the App itself talks to them                               |
| Kubernetes API (`6443`), kubelet (`10250`) | **Never** | Full control over the cluster                                   |
| SSH (`22`)                                 | **Never** | Full control over the server                                    |
| Apps with private data and no login        | **Never** | Anyone could read the data                                      |

Need one of the "never" services on the road? Use the VPN into the home network, not a public
route.

**When in doubt, it stays internal.** Ask: *would it be fine if a stranger opened every page of it?*

---

## What keeps internal services internal

| Layer         | Protection                                                                                  | Where                                                |
|---------------|---------------------------------------------------------------------------------------------|------------------------------------------------------|
| Router        | Only WAN `443` → server `8444` is forwarded. UPnP must be off                                    | Router UI (not in Git)                               |
| Traefik       | Internal routes list only `websecure`, so the `public` entry point does not know them        | `entryPoints` in each `IngressRoute`                 |
| Traefik       | `asDefault: true` on `websecure`: a route **without** an entry point stays internal          | `infrastructure/controllers/traefik/values.yaml`     |
| CI            | `public-routes` fails if a route outside `apps/public/` uses the `public` entry point       | `scripts/check-public-routes.sh`                     |
| Host firewall | SSH and the Kubernetes API accept only the home network and the VPN                          | `ADMIN_NETS` in `server/setup.sh` ([server.md](server.md)) |

- ⚠️ **Never forward to port `443` of the server.** That would publish Argo CD, Grafana and
  everything else at once.
- ⚠️ **The host firewall does not protect Traefik.** k3s forwards `80`, `443` and `8444` past
  `firewalld`. For these ports the router and the entry points decide.
- **DNS is not protection.** A missing or internal DNS record hides nothing, because an attacker
  can send any hostname to the public IP.
- **No `NodePort` or extra `LoadBalancer` Services.** They open ports on the server without
  going through Traefik.

---

## Checklist: publish a service

### 1. Is it ready?

- [ ] The App lives in `apps/public/`. If not, move the folder – its Application and data stay
- [ ] Everyone may see **every** page, or the App has its own login
- [ ] Admin pages, metrics and debug endpoints are not served on the public host
- [ ] Legal notice and privacy policy are in place, if the site needs them
- [ ] Data has a backup outside the server, and a restore was tested once. The nightly dumps are on
  the server itself, so they need a copy elsewhere ([backup.md](backup.md))
- [ ] The image has a fixed version (not `latest`) and gets updates
- [ ] Containers run without root and with a memory limit ([apps.md](apps.md#checklist))
- [ ] A NetworkPolicy limits what the App can reach, so a break-in does not spread

### 2. Add the public route

Use the hostname `<app>.caesarlabs.org`, **without** `lab`. The certificate for
`*.caesarlabs.org` applies automatically. It covers one level only: not `a.b.caesarlabs.org` and
not `caesarlabs.org` itself.

- [ ] **IngressRoute:** a separate file `ingressroute-public.yaml`, listed in the App's
  `kustomization.yaml`:

  ```yaml
  apiVersion: traefik.io/v1alpha1
  kind: IngressRoute
  metadata:
    name: <app>-public
    namespace: <app>
  spec:
    entryPoints:
      - public
    routes:
      - match: Host(`<app>.caesarlabs.org`)
        kind: Rule
        services:
          - name: <service>
            port: 80
    tls: {}
  ```

- [ ] **Or standard Ingress** (e.g. from a Helm chart): this annotation, set through the chart's
  values:

  ```yaml
  traefik.ingress.kubernetes.io/router.entrypoints: public,websecure
  ```

To publish only a part of an App, narrow the match, e.g. ``Host(`…`) && PathPrefix(`/blog`)``.
Remember that its CSS, scripts and images need to be reachable too.

- [ ] PR merged and the App's Application is `Synced` and `Healthy`

### 3. Test at home, before it is public

`200` (or a redirect) expected. Without `-k`, so `curl` also checks the certificate:

```bash
curl -s -o /dev/null -w "%{http_code}\n" \
  --resolve <app>.caesarlabs.org:8444:192.168.2.194 https://<app>.caesarlabs.org:8444/
```

### 4. Open it

- [ ] **DNS:** in Cloudflare, an `A` record `<app>` → public IP, *DNS only*. One record per App,
  no `*` record
- [ ] **Router:** TCP, public port `443` → local port **`8444`**, device `192.168.2.194`. Needed
  once for all public Apps

### 5. Test from outside

Use a phone hotspot, VPN off.

- [ ] The new App answers with `200` (or a redirect):

  ```bash
  curl -s -o /dev/null -w "%{http_code}\n" https://<app>.caesarlabs.org/
  ```

- [ ] Internal services **all** answer with `404`:

  ```bash
  IP=$(dig +short <app>.caesarlabs.org @1.1.1.1)
  for h in argocd grafana traefik mental podinfo; do
    curl -sk -o /dev/null -w "$h %{http_code}\n" \
      --resolve $h.lab.caesarlabs.org:443:$IP https://$h.lab.caesarlabs.org/
  done
  ```

- [ ] All other ports are closed (`timed out` or `refused`):

  ```bash
  for p in 22 80 6443 8444 10250; do nc -vz -G 3 $IP $p; done
  ```

> ⚠️ An internal service answers with anything but `404`? **Disable the port forwarding in the
> router first**, then look for the cause.

---

## Checklist: keep a service internal

- [ ] Hostname `<app>.lab.caesarlabs.org`
- [ ] The `IngressRoute` lists **only** `websecure`, or the `Ingress` has no entry point annotation
- [ ] The Service is a `ClusterIP`
- [ ] No DNS record outside `lab`
- [ ] From the home network, the public entry point answers with `404`:

  ```bash
  curl -sk -o /dev/null -w "%{http_code}\n" \
    --resolve <app>.lab.caesarlabs.org:8444:192.168.2.194 https://<app>.lab.caesarlabs.org:8444/
  ```

---

## Take a service offline

1. **Urgent:** disable the port forwarding in the router. All public Apps are offline at once.
2. Remove the public route (`ingressroute-public.yaml` or the annotation) → PR → merge.
3. Delete the DNS record in Cloudflare.
4. No public App left? Leave the port forwarding disabled.

---

## Regular check

CI already rejects public routes outside `apps/public/`. It cannot tell whether an App **in**
`apps/public/` should be online yet, or whether someone changed a route by hand in the cluster. So
look at both from time to time.

Lists every public route in Git. Each hit must be a service that is meant to be public:

```bash
grep -rnE '^ *- public$|router\.entrypoints:.*public' --include='*.yaml' apps infrastructure monitoring
```

The same in the cluster:

```bash
kubectl get ingressroutes -A -o json \
  | jq -r '.items[] | select((.spec.entryPoints // []) | index("public")) | "\(.metadata.namespace)/\(.metadata.name)"'
kubectl get ingress -A -o json \
  | jq -r '.items[] | select(.metadata.annotations["traefik.ingress.kubernetes.io/router.entrypoints"] // "" | contains("public")) | "\(.metadata.namespace)/\(.metadata.name)"'
```

Only the `traefik` Service should show up here:

```bash
kubectl get svc -A | grep -E 'LoadBalancer|NodePort'
```

---

## Rate limit

Each client IP may send 25 requests per second on average, with bursts of up to 100
(`infrastructure/configs/traefik-middlewares/rate-limit.yaml`). Above that, Traefik answers with
`429 Too Many Requests`. It applies to everything on `public`, not to internal services.

This needs `externalTrafficPolicy: Local` on the Traefik Service. Without it Traefik may see an
internal address instead of the visitor's, and all visitors would share one limit.

---

## Troubleshooting

| Symptom                                       | Cause / fix                                                                                     |
|-----------------------------------------------|-------------------------------------------------------------------------------------------------|
| `404` on the public host                      | The route does not list `public`, or the hostname does not match. Check with the test from step 3. |
| Page loads without styles or images           | The route matches only some paths, so CSS and scripts get a `404`.                              |
| Certificate warning, `*.lab.caesarlabs.org`   | `kubectl -n traefik get certificate wildcard-public` is not `Ready`, or the host is not covered by `*.caesarlabs.org`. |
| Timeout from outside, step 3 works            | Port forwarding is missing or disabled, or the DNS record points to an old IP.                  |
| Works from outside, but not at home           | The router does not support its own public IP from inside (NAT loopback). Test from a hotspot.   |
| CI check `public-routes` fails                | A route outside `apps/public/` uses the `public` entry point. The log names the folder and the route. Remove `public`, or move the App to `apps/public/`. |
| Visitors get `429`                            | Rate limit reached. Many files per page? Raise `burst`.                                         |
| All visitors share one rate limit             | `kubectl -n traefik get svc traefik -o jsonpath='{.spec.externalTrafficPolicy}'` must print `Local`. The access log does not contain client IPs ([logging.md](logging.md#privacy)). |
