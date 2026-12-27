# Certificates

All HTTPS traffic in the cluster uses certificates from **Let's Encrypt**, issued and renewed
automatically by **cert-manager**. A single **wildcard certificate** for `*.lab.caesarlabs.org`
is used by Traefik as the default certificate for every service. Public Apps use a second one for
`*.caesarlabs.org` ([public-access.md](public-access.md)).

---

## Overview

```
ClusterIssuer (letsencrypt-staging / letsencrypt-prod)
        │ used by
        ▼
Certificate "wildcard-lab"  ──creates──►  Secret "wildcard-lab-tls"  (namespace traefik)
                                                    │ referenced by
                                                    ▼
                                          TLSStore "default"  ──►  Traefik serves it for every HTTPS request
```

| Component        | Purpose                                                                      |
|------------------|------------------------------------------------------------------------------|
| **cert-manager** | Requests, stores and renews certificates                                      |
| **ClusterIssuer**| Defines *where* certificates come from (Let's Encrypt) and *how* domain ownership is proven (DNS-01 via Cloudflare) |
| **Certificate**  | An "order": which names, which issuer, which secret to store the result in   |
| **TLSStore**     | Traefik resource that makes the wildcard certificate the default             |

---

## How a certificate is issued (DNS-01 challenge)

```
1. cert-manager asks Let's Encrypt for a certificate for *.lab.caesarlabs.org
2. Let's Encrypt: "Prove you own the domain – create this TXT record"
3. cert-manager creates _acme-challenge.lab.caesarlabs.org via the Cloudflare API
4. cert-manager checks the record itself (using public resolvers 1.1.1.1 / 9.9.9.9)
5. Let's Encrypt verifies the record → issues the certificate
6. cert-manager stores it in the secret wildcard-lab-tls and removes the TXT record
7. Renewal happens automatically well before expiry
```

**Why DNS-01:**

- Let's Encrypt does **not** need to reach the server – valid certificates for purely internal
  services, no open ports.
- Wildcard certificates are **only** available via DNS-01.

---

## Issuers: staging vs. prod

| | `letsencrypt-staging` | `letsencrypt-prod` |
|---|---|---|
| Rate limits | Very generous | Strict (failed attempts count) |
| Certificate | **Not trusted** – browser warning, issuer contains "(STAGING)" | Trusted |
| Use for | Testing the whole chain | After staging works |

**Rule:** Always test with staging first. Repeated failures against prod can lock the domain
out for a week.

---

## Why one wildcard certificate

- New services need **no certificate configuration** – just a hostname.
- Fewer requests to Let's Encrypt → no rate-limit issues.
- **Privacy:** every public certificate is published in *Certificate Transparency logs*.
  Individual certificates would expose every service name; the wildcard only shows
  `*.lab.caesarlabs.org`.

**Limits of the wildcard:**

- Covers exactly **one level**: `grafana.lab.caesarlabs.org` ✅,
  `a.b.lab.caesarlabs.org` ❌, `lab.caesarlabs.org` itself ❌.

---

## Using certificates in apps

### Standard Kubernetes Ingress

List the host under `tls` **without** `secretName` – Traefik then serves the default
(wildcard) certificate:

```yaml
spec:
  ingressClassName: traefik
  rules:
    - host: grafana.lab.caesarlabs.org
      # …
  tls:
    - hosts:
        - grafana.lab.caesarlabs.org
```

### Traefik IngressRoute

```yaml
spec:
  entryPoints:
    - websecure
  # …
  tls: {}
```

### A dedicated certificate (exception)

Only needed for names outside `*.lab.caesarlabs.org` and `*.caesarlabs.org`: create a separate `Certificate`
in the app's namespace and reference its secret via `secretName`.

---

## Files

| File | Content |
|------|---------|
| `infrastructure/controllers/cert-manager/` | cert-manager Helm chart via Kustomize `helmCharts` + `values.yaml` (incl. CRDs) |
| `infrastructure/configs/cluster-issuers/letsencrypt-staging.yaml` | Staging ClusterIssuer |
| `infrastructure/configs/cluster-issuers/letsencrypt-prod.yaml` | Prod ClusterIssuer |
| `infrastructure/configs/cluster-issuers/cloudflare-api-token.sealed.yaml` | Cloudflare API token (Sealed Secret) |
| `infrastructure/configs/wildcard-cert/certificate.yaml` | Wildcard `Certificate` for `*.lab.caesarlabs.org` |
| `infrastructure/configs/wildcard-cert/certificate-public.yaml` | Wildcard `Certificate` for `*.caesarlabs.org` (public Apps) |
| `infrastructure/configs/wildcard-cert/tlsstore.yaml` | Traefik `TLSStore`: default certificate, plus the public one picked by hostname |

The secrets `wildcard-lab-tls` and `wildcard-public-tls` are **created by cert-manager** and are not
stored in Git.

---

## cert-manager configuration notes

| Value | Why |
|-------|-----|
| `crds.enabled: true` | Installs the CRDs (`Certificate`, `ClusterIssuer`, …) |
| `crds.keep: true` | Adds `helm.sh/resource-policy: keep` to the CRDs. Only Helm itself honours it – Argo CD renders the chart with `helm template` and would prune the CRDs (and with them all certificates and issuers) if cert-manager were removed from Git |
| `dns01RecursiveNameservers: "1.1.1.1:53,9.9.9.9:53"` + `dns01RecursiveNameserversOnly: true` | The self-check uses public DNS instead of the router (caching / DNS rebind protection could hide the TXT record) |
| `prometheus.servicemonitor.enabled: true` | Prometheus scrapes cert-manager. The `ServiceMonitor` CRD comes from `prometheus-operator-crds` in the same wave ([ADR 0003](adr/0003-prometheus-crds-in-infra-controllers.md)). Grafana dashboard: [dashboards.md](dashboards.md#upstream-dashboards) |

---

## Cloudflare API token

| Property | Value |
|----------|-------|
| Name | `cert-manager-caesarlabs` |
| Type | User API token |
| Permissions | **DNS: Edit**, **Zone: Read** |
| Scope | Only zone `caesarlabs.org` |
| Expiry | None – rotate manually if needed |
| Stored in | Password manager + `cloudflare-api-token.sealed.yaml` |

The secret must live in the **`cert-manager`** namespace – ClusterIssuers look up their
secrets there.

**Rotation:** create a new token in Cloudflare → seal it again (see [secrets.md](secrets.md#change-a-secret)) → PR → merge →
delete the old token in Cloudflare.

---

## Go-live procedure (December)

1. Argo CD syncs `infra-controllers` (cert-manager, Traefik, Sealed Secrets) – sync wave 0.
2. Once it is healthy, Argo CD syncs `infra-configs` (issuers, wildcard certificate, TLSStore) – sync wave 1.
3. Check the staging certificate (see *Operations*). Browser shows a warning with
   "(STAGING)" in the issuer – expected.
4. PR: change `issuerRef.name` in `certificate.yaml` to `letsencrypt-prod`.
   cert-manager re-issues the certificate automatically.
5. Verify the trusted certificate in the browser.
6. **Only then** add HSTS to the `security-headers` middleware – start with
   `stsSeconds: 300`, raise to `31536000` after a week. Never set `stsPreload`.

> ⚠️ HSTS + an untrusted (staging) certificate = browsers block access with no way to proceed.

---

## Operations

### Status

```bash
kubectl get certificate -A
kubectl describe certificate wildcard-lab -n traefik
```

`READY: True` = certificate issued and valid.

### Follow an issuance

```bash
kubectl get certificaterequests,orders,challenges -A
kubectl describe challenge <name> -n traefik
```

### Inspect the served certificate

```bash
echo | openssl s_client -connect traefik.lab.caesarlabs.org:443 \
  -servername traefik.lab.caesarlabs.org 2>/dev/null | openssl x509 -noout -issuer -subject -dates
```

### Force a renewal

```bash
cmctl renew wildcard-lab -n traefik
```

(`cmctl` via `brew install cmctl`.) Alternative without cmctl: delete the secret
`wildcard-lab-tls` – cert-manager recreates it immediately. Safe, because the secret is not
managed in Git.

---

## Monitoring

- cert-manager ships a `ServiceMonitor` (see the configuration notes above).
- Alerts `CertificateExpiringSoon` (< 14 days left) and `CertificateNotReady` are sent to
  Telegram – an unnoticed failed renewal is a classic outage. Rules and routing:
  [notifications.md](notifications.md#alert-rules).

---

## Troubleshooting

| Symptom | Likely cause / fix |
|---------|--------------------|
| `Certificate` stays `READY: False` | Check `kubectl describe certificate` and the related `challenge`. |
| Challenge: `Cloudflare API error` / `403` | Token wrong, expired or missing permissions / wrong zone. Verify with Cloudflare's token verify endpoint. |
| Challenge: `secret "cloudflare-api-token" not found` | Secret not in namespace `cert-manager`, or the Sealed Secrets controller could not decrypt it – check `kubectl get sealedsecret -n cert-manager` (see [secrets.md](secrets.md#troubleshooting)). |
| Challenge: `propagation check failed` | TXT record not visible yet – wait; check with `dig TXT _acme-challenge.lab.caesarlabs.org @1.1.1.1`. |
| `no matches for kind "ClusterIssuer"` | cert-manager CRDs not installed yet – `infra-configs` (wave 1) must only sync after `infra-controllers` (wave 0) is healthy. Check that the Application health check is in the Argo CD `values.yaml`. |
| `429 Too Many Requests` / rate limited | Too many prod attempts – switch back to staging and wait (limits reset after up to a week). |
| Browser shows "TRAEFIK DEFAULT CERT" | Secret `wildcard-lab-tls` missing or TLSStore not applied – check the certificate status. |
| Browser warning with "(STAGING)" issuer | Expected while using `letsencrypt-staging`. |
