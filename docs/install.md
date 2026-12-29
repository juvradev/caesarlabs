# Install

From an empty machine to the complete cluster with all its data. Work through this page **from top
to bottom**, on every install, reinstall or move. Nothing else is applied by hand.

| Step                                                        | Where            | Result                               |
|-------------------------------------------------------------|------------------|--------------------------------------|
| [1. Save the old server](#1-save-the-old-server)            | Server, laptop   | `backups.tar` on the laptop          |
| [2. Router and DNS](#2-router-and-dns)                      | Router, browser  | The server has its fixed address     |
| [3. Rocky Linux](#3-rocky-linux)                            | Server           | Updated system with one normal user  |
| [4. SSH key](#4-ssh-key)                                    | Laptop           | Login without a password             |
| [5. Run the setup script](#5-run-the-setup-script)          | Laptop, server   | k3s runs                             |
| [6. Connect kubectl](#6-connect-kubectl)                    | Server, laptop   | The node is `Ready`                  |
| [7. Load the sealing key](#7-load-the-sealing-key)          | Laptop           | Sealed Secrets can be decrypted      |
| [8. Install Argo CD](#8-install-argo-cd)                    | Laptop           | Argo CD runs                         |
| [9. Apply the Root Application](#9-apply-the-root-application) | Laptop        | Everything in Git is deployed        |
| [10. Restore the databases](#10-restore-the-databases)      | Laptop, server   | The Apps have their data back        |
| [11. Set the Argo CD password](#11-set-the-argo-cd-password) | Laptop          | Your own login                       |
| [12. Final check](#12-final-check)                          | Laptop           | Everything works                     |

⚠️ Keep the order. The sealing key must be in the cluster before Argo CD installs the Sealed Secrets
controller, and the databases must exist before they can be restored.

---

## What you need

Everything is in Git, except this:

| What                    | Where it is                                                                    |
|-------------------------|--------------------------------------------------------------------------------|
| Private sealing key     | `~/.config/caesarlabs/sealing-key.key` on the laptop, copy in the password manager |
| Database dumps          | On the old server, step 1 copies them to the laptop                            |
| Logins                  | Password manager: router, Cloudflare, Grafana, Traefik dashboard               |
| Tools on the laptop     | [README](../README.md), section *Local setup*                                  |

All laptop commands run in the **repository root** on an up-to-date `main`:

```bash
git switch main && git pull
```

Check that the sealing key belongs to the certificate in Git. It must print `OK`:

```bash
diff <(openssl x509 -in infrastructure/controllers/sealed-secrets/sealing-key.crt -noout -pubkey) \
  <(openssl pkey -in ~/.config/caesarlabs/sealing-key.key -pubout) && echo OK
```

File missing? Restore it from the password manager first. Without this key, no secret in Git can be
used ([secrets.md](secrets.md#the-private-sealing-key-was-lost)).

---

## 1. Save the old server

**First install, no old server?** Skip this step and step 10.

⚠️ A reinstall deletes `/srv/caesarlabs` with all databases **and** their backups.

1. On the laptop, run a fresh backup. The log must show `OK` for every database:

   ```bash
   JOB=backup-$(date +%H%M%S)
   kubectl -n cnpg-system create job --from=cronjob/postgres-backup $JOB
   kubectl -n cnpg-system wait job/$JOB --for=condition=Complete --timeout=5m
   kubectl -n cnpg-system logs job/$JOB
   ```

2. On the server, pack the dumps:

   ```bash
   sudo tar -C /srv/caesarlabs -cf ~/backups.tar backups
   sudo chown $USER ~/backups.tar
   ```

3. On the laptop, copy them **outside the repository** and look inside. The dumps from today must be
   listed:

   ```bash
   scp caesarlabs:backups.tar ~/backups.tar
   tar -tvf ~/backups.tar
   ```

Metrics and logs are not saved. They start empty.

---

## 2. Router and DNS

- [ ] **Fixed address:** a DHCP reservation for `192.168.2.194`. The server itself uses DHCP.
- [ ] **UPnP** is off.
- [ ] **Port forwarding** is off until step 12 is done.
- [ ] **DNS:** in Cloudflare, an `A` record `*.lab` → `192.168.2.194`, *DNS only*.

### Another address or network

Only if it is no longer `192.168.2.194`. Change these places, and merge the two in Git **before**
step 5:

| Place                              | What                                                          |
|------------------------------------|---------------------------------------------------------------|
| `apps/public/mental/values.yaml`   | `kubeAPIServer.cidrs`, otherwise the database cannot start    |
| `server/setup.sh`                  | `ADMIN_NETS`: home network and VPN, otherwise you lock yourself out |
| Router, Cloudflare                 | DHCP reservation, port forwarding, the `*.lab` record         |
| `~/.ssh/config`, `~/.kube/config`  | On the laptop, steps 4 and 6                                  |

The address also appears in the commands on this page.

---

## 3. Rocky Linux

- [ ] Install a minimal Rocky Linux with the hostname `caesarlabs-01`. k3s uses it as node name.
- [ ] Give `/` most of the disk. The installer often reserves a large part for `/home`, but all data
  lives in `/srv` and `/var`.
- [ ] Create a normal user with administrator rights. If the installer did not do it, as root:

  ```bash
  useradd -m -G wheel <user>
  passwd <user>
  ```

- [ ] Install all updates and reboot:

  ```bash
  sudo dnf upgrade -y
  sudo reboot
  ```

---

## 4. SSH key

The setup script turns off password login, so the key has to work first. On the laptop:

1. Only if `~/.ssh/caesarlabs` does not exist yet, create a key with a passphrase:

   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/caesarlabs -C "caesarlabs-01"
   ```

2. After a reinstall, forget the old server:

   ```bash
   ssh-keygen -R 192.168.2.194
   ssh-keygen -R caesarlabs
   ```

3. Copy the key to the server:

   ```bash
   ssh-copy-id -i ~/.ssh/caesarlabs.pub <user>@192.168.2.194
   ```

4. `~/.ssh/config` must contain:

   ```
   Host caesarlabs 192.168.2.194
     HostName 192.168.2.194
     User <user>
     IdentityFile ~/.ssh/caesarlabs
     IdentitiesOnly yes
     AddKeysToAgent yes
     UseKeychain yes
   ```

5. Test it. The output must be `root`:

   ```bash
   ssh -t caesarlabs sudo whoami
   ```

---

## 5. Run the setup script

What it does: [server.md](server.md#what-the-script-does).

1. On the laptop, copy the whole folder:

   ```bash
   scp -r server caesarlabs:
   ```

2. On the server, open a **second** SSH connection and keep it open. It is your way back in if
   something is wrong with SSH or the firewall. Then run:

   ```bash
   sudo ~/server/setup.sh
   ```

   It is done when it prints `==> Done` and the k3s version. Warnings like `ALREADY_ENABLED` or
   `NOT_ENABLED` are normal. If it stops earlier, fix the error and run it again.

3. On the laptop, test a **new** connection before you close the open ones:

   ```bash
   ssh caesarlabs hostname
   ```

---

## 6. Connect kubectl

⚠️ This replaces `~/.kube/config` on the laptop. Make a copy first if it contains other clusters.

1. On the server:

   ```bash
   sudo install -m 0600 -o "$USER" /etc/rancher/k3s/k3s.yaml ~/k3s.yaml
   ```

2. On the laptop:

   ```bash
   mkdir -p ~/.kube
   scp caesarlabs:k3s.yaml ~/.kube/config
   chmod 600 ~/.kube/config
   sed -i '' 's/127.0.0.1/192.168.2.194/' ~/.kube/config
   ssh caesarlabs rm k3s.yaml
   kubectl get nodes
   ```

The node must be `Ready`. The file gives full control over the cluster, so never commit or share it.

---

## 7. Load the sealing key

```bash
kubectl -n kube-system create secret tls sealing-key \
  --cert=infrastructure/controllers/sealed-secrets/sealing-key.crt \
  --key="$HOME/.config/caesarlabs/sealing-key.key"
kubectl -n kube-system label secret sealing-key \
  sealedsecrets.bitnami.com/sealed-secrets-key=active
```

It must be listed here:

```bash
kubectl -n kube-system get secret -l sealedsecrets.bitnami.com/sealed-secrets-key
```

**Why now:** on its first start, the controller looks for a Secret with this label. If there is none,
it generates its own key and cannot decrypt the Sealed Secrets in Git.

---

## 8. Install Argo CD

```bash
kustomize build --enable-helm infrastructure/controllers/argocd \
  | kubectl apply --server-side -f -
kubectl -n argocd rollout status deployment/argocd-server
```

These are the same manifests Argo CD manages itself afterwards, so nothing can drift from Git.
`--server-side` is needed because the CRDs are too large for a normal apply.

---

## 9. Apply the Root Application

```bash
kubectl apply -f clusters/caesarlabs/root.yaml
kubectl -n argocd get applications -w
```

Argo CD now installs one Layer after the other. Each one waits until the previous one is healthy:

| Wave | Application         | Brings                                                                     |
|------|---------------------|----------------------------------------------------------------------------|
| 0    | `infra-controllers` | Argo CD itself, Traefik, cert-manager, Sealed Secrets, CloudNativePG       |
| 1    | `infra-configs`     | Certificates, internal routes, Argo CD messages to Telegram, nightly backup |
| 2    | `monitoring`        | Prometheus, Alertmanager, Grafana, Loki, Alloy, dashboards, alerts         |
| 3    | one per App         | `mental`, `podinfo`                                                        |

Continue when **all** Applications are `Synced` and `Healthy` (stop watching with `Ctrl+C`).

⚠️ Let's Encrypt issues the same certificate at most **5 times a week**. If you practise the install
several times, see [certificates.md](certificates.md#issuers).

---

## 10. Restore the databases

The databases exist now, but they are empty.

1. On the laptop:

   ```bash
   scp ~/backups.tar caesarlabs:
   ```

2. On the server:

   ```bash
   sudo tar -C /srv/caesarlabs -xpf ~/backups.tar
   sudo restorecon -R /srv/caesarlabs/backups
   rm ~/backups.tar
   ```

3. Restore **every** database as described in [backup.md](backup.md#restore-a-database). This command
   lists them:

   ```bash
   kubectl get clusters.postgresql.cnpg.io -A
   ```

Do it now, not in a few weeks: the dumps keep their old date and are deleted after 30 days as usual.

---

## 11. Set the Argo CD password

Argo CD generates a new password on every install:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo
```

Set your own, store it in the password manager and delete the generated one:

```bash
argocd login argocd.lab.caesarlabs.org --username admin --grpc-web
argocd account update-password
kubectl -n argocd delete secret argocd-initial-admin-secret
```

All other logins are Sealed Secrets and work as before.

---

## 12. Final check

| Command                                                      | Expected                              |
|--------------------------------------------------------------|---------------------------------------|
| `kubectl -n argocd get applications`                         | All `Synced` and `Healthy`            |
| `kubectl get pods -A`                                        | Every Pod is `Running` or `Completed` |
| `kubectl get sealedsecrets -A`                               | `SYNCED` is `True`                    |
| `kubectl get certificate -A`                                 | `READY` is `True`                     |
| `kubectl get clusters.postgresql.cnpg.io -A`                 | `Cluster in healthy state`            |
| `curl -s https://podinfo.lab.caesarlabs.org`                 | A JSON answer, no certificate error   |

- [ ] These pages open without a warning, and the login works:
  [Argo CD](https://argocd.lab.caesarlabs.org), [Grafana](https://grafana.lab.caesarlabs.org),
  [Traefik](https://traefik.lab.caesarlabs.org/dashboard/), [mental](https://mental.lab.caesarlabs.org)
- [ ] The restored data is there.
- [ ] Both test messages arrive in Telegram ([notifications.md](notifications.md#sending-a-test-message)).
- [ ] A backup runs without an error ([backup.md](backup.md#run-a-backup-now)).
- [ ] Public Apps: turn the port forwarding on, then test from outside
  ([public-access.md](public-access.md#4-open-it)).
- [ ] Delete `~/backups.tar` on the laptop once every App is checked.

---

## Troubleshooting

For the setup script, SSH and k3s see [server.md](server.md#troubleshooting).

| Symptom | Cause / fix |
|---------|-------------|
| `SealedSecret`: `no key could decrypt secret` | Step 7 was skipped or came too late. Delete the generated key (`kubectl -n kube-system get secret -l sealedsecrets.bitnami.com/sealed-secrets-key`), repeat step 7, then `kubectl -n kube-system rollout restart deployment/sealed-secrets-controller`. |
| Step 8 fails with `no matches for kind …` | A resource that needs a CRD was added to `infrastructure/controllers/argocd`. Move it to `infrastructure/configs/argocd-*`. |
| A Layer does not start | The one before is not healthy. Look for the unhealthy resource: `kubectl -n argocd describe application <name>`. |
| A Layer is `Healthy` but deploys nothing | Its folder has no `kustomization.yaml` at the top level. |
| `infra-controllers` fails with `no matches for kind "ServiceMonitor"` | `prometheus-operator-crds` is missing in `infrastructure/controllers/kustomization.yaml` ([ADR 0003](adr/0003-prometheus-crds-in-infra-controllers.md)). |
| Certificate not `Ready` | [certificates.md](certificates.md#troubleshooting) |
| `mental-db` does not become healthy | The server address in `apps/public/mental/values.yaml` is wrong ([step 2](#another-address-or-network)). |
| `*.lab.caesarlabs.org` does not resolve at home | The router blocks DNS answers with private addresses (rebind protection). Add an exception for `caesarlabs.org`. |
| Argo CD is not reachable yet | `kubectl -n argocd port-forward svc/argocd-server 8080:80`, then open `http://localhost:8080`. |
| No message in Telegram | [notifications.md](notifications.md#troubleshooting) |
