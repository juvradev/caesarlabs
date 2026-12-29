# Server

Argo CD restores everything **inside** the cluster from Git. The server **below** it is set up by
`server/setup.sh`: it turns a fresh Rocky Linux into the machine this repository expects.

```
1. Prepare: router, Rocky Linux, SSH key  →  2. setup.sh  →  3. Follow up: kubeconfig, sealing key, Argo CD
```

Run the script in three cases:

| When                               | Read                                        |
|------------------------------------|---------------------------------------------|
| New or reinstalled server          | Steps 1 to 3 below                          |
| A file in `server/` changed        | [Change a setting](#change-a-setting)       |
| New k3s version                    | [Update k3s](#update-k3s)                   |

⚠️ **Nothing in `server/` is applied automatically.** Argo CD does not manage the server. A merged
change only takes effect after you copied the folder and ran the script.

---

## What the script does

| Step              | What happens                                                                  | File                         |
|-------------------|-------------------------------------------------------------------------------|------------------------------|
| Checks            | Stops if it does not run as root, or if no normal user has an SSH key         | –                            |
| Packages          | Installs what the next steps need                                             | –                            |
| Time              | Time zone and public time servers, waits until the clock is in sync           | `server/chrony.conf`         |
| Automatic updates | Installs security updates every day between 6:00 and 7:00, never reboots      | `server/dnf-automatic.conf`  |
| SSH               | Login only with a key, no root login                                          | `server/sshd-hardening.conf` |
| Kernel settings   | Higher inotify limits, otherwise `Too many open files`                        | `server/sysctl-inotify.conf` |
| Data folders      | `/srv/caesarlabs/volumes` and `/srv/caesarlabs/backups` with the SELinux label | –                            |
| Firewall          | SSH and the Kubernetes API only from the home network and the VPN             | –                            |
| k3s               | Installs the pinned version with its configuration and restarts k3s           | `server/k3s-config.yaml`     |

- The versions and networks are variables at the top of `server/setup.sh`.
- The server always needs the **whole `server/` folder**, not only `setup.sh`: the script copies the
  other files from there to their place.
- Running it again is safe. k3s restarts each time: the Kubernetes API is gone for a moment, running
  Pods keep running.
- It never touches Apps or databases.

---

## 1. Prepare

### Before you reinstall an existing server

- [ ] ⚠️ **Save the data first.** A reinstall deletes `/srv/caesarlabs` with all databases **and their
  backups**. Copy them to the laptop ([backup.md](backup.md#copy-the-backups-to-the-laptop)).
- [ ] The private sealing key is in the password manager. Without it, no Sealed Secret in Git can be
  decrypted ([secrets.md](secrets.md#sealing-key)).

### Router

- [ ] The server always gets the same address: a DHCP reservation for `192.168.2.194`. The server
  itself uses DHCP and has no fixed address of its own.
- [ ] UPnP is off.
- [ ] Port forwarding: leave it off until the cluster runs. Only WAN `443` → `8444` is ever needed
  ([public-access.md](public-access.md)).

If the address changes, adapt these places too:

| Place                              | What                                                |
|------------------------------------|-----------------------------------------------------|
| `apps/public/mental/values.yaml`   | Address of the Kubernetes API that Postgres may reach |
| `server/setup.sh`                  | `ADMIN_NETS`, if the network changes                |
| `~/.kube/config`, `~/.ssh/config`  | On the laptop                                       |
| Cloudflare                         | `*.lab.caesarlabs.org`                              |
| Router                             | Port forwarding                                     |

### Rocky Linux

- [ ] Install a minimal Rocky Linux with the hostname `caesarlabs-01`. k3s uses it as node name.
- [ ] Give `/` most of the disk. The installer often reserves a large part for `/home`, but all data
  lives in `/srv` and `/var`.
- [ ] Create a normal user with administrator rights (group `wheel`). If the installer did not do
  it, run this as root:

  ```bash
  useradd -m -G wheel <user>
  passwd <user>
  ```

- [ ] Install all updates and reboot, so that the script runs on the newest kernel:

  ```bash
  sudo dnf upgrade -y
  sudo reboot
  ```

### SSH key

The script turns off password login, so the key has to work **before** you run it.

- [ ] On the laptop, create a key with a passphrase. Skip this if `~/.ssh/caesarlabs` exists:

  ```bash
  ssh-keygen -t ed25519 -f ~/.ssh/caesarlabs -C "caesarlabs-01"
  ```

- [ ] Copy it to the server:

  ```bash
  ssh-copy-id -i ~/.ssh/caesarlabs.pub <user>@192.168.2.194
  ```

- [ ] Add the server to `~/.ssh/config` on the laptop:

  ```
  Host caesarlabs 192.168.2.194
    HostName 192.168.2.194
    User <user>
    IdentityFile ~/.ssh/caesarlabs
    IdentitiesOnly yes
    AddKeysToAgent yes
    UseKeychain yes
  ```

- [ ] Test it. The output must be `root`:

  ```bash
  ssh -t caesarlabs sudo whoami
  ```

After a reinstall, SSH warns about a changed host key. That is expected in this case. Remove the old
one with `ssh-keygen -R 192.168.2.194` and `ssh-keygen -R caesarlabs`.

---

## 2. Run the script

1. **On the laptop**, copy the folder from an up-to-date `main`:

   ```bash
   git switch main && git pull
   scp -r server caesarlabs:
   ```

2. **On the server**, open a second SSH connection and keep it open. It is your way back in if
   something is wrong with SSH or the firewall.

3. Run the script:

   ```bash
   sudo ~/server/setup.sh
   ```

   Warnings like `ALREADY_ENABLED` or `NOT_ENABLED` are normal. The script is done when it prints
   `==> Done` and the k3s version. If it stops earlier, fix the error and run it again.

4. **Test a new SSH connection** before you close the open ones:

   ```bash
   ssh caesarlabs hostname
   ```

5. Check the server:

   ```bash
   timedatectl show -p NTPSynchronized                     # yes
   systemctl list-timers dnf-automatic.timer               # next run is listed
   sudo firewall-cmd --list-all                            # two rules per network, no ssh or cockpit service
   sudo systemctl is-active k3s                            # active
   ```

---

## 3. Follow up

### New server

1. **Copy the kubeconfig.** ⚠️ This replaces `~/.kube/config` on the laptop. Make a copy first if it
   contains other clusters.

   On the server:

   ```bash
   sudo install -m 0600 -o "$USER" /etc/rancher/k3s/k3s.yaml ~/k3s.yaml
   ```

   On the laptop:

   ```bash
   mkdir -p ~/.kube
   scp caesarlabs:k3s.yaml ~/.kube/config
   chmod 600 ~/.kube/config
   sed -i '' 's/127.0.0.1/192.168.2.194/' ~/.kube/config
   ssh caesarlabs rm k3s.yaml
   ```

   The file gives full control over the cluster, so never commit or share it.

2. **Check the node.** It must be `Ready`:

   ```bash
   kubectl get nodes
   ```

3. **Load the sealing key, install Argo CD and apply the Root Application:** continue with
   [bootstrap.md](bootstrap.md#2-load-the-sealing-key). The order matters.

4. **Restore the databases.** Argo CD creates them empty. Copy the dumps back and restore each one
   ([backup.md](backup.md#bring-them-back)).

### Existing server

```bash
kubectl get nodes
kubectl -n argocd get applications
kubectl get pods -A | grep -vE 'Running|Completed'
```

The node is `Ready`, all Applications are `Healthy`, and the last command shows only the header. Give
it a few minutes after the restart.

---

## Change a setting

1. Change the file in `server/` on a branch, open a PR and merge it. Never edit the files on the
   server: the next run overwrites them.
2. [Run the script](#2-run-the-script), then check the [existing server](#existing-server).

The script only **adds** firewall rules. If you remove a network from `ADMIN_NETS`, remove its rules
on the server by hand. `sudo firewall-cmd --list-rich-rules` shows them:

```bash
sudo firewall-cmd --permanent --remove-rich-rule='<rule>'
sudo firewall-cmd --reload
```

---

## Update k3s

k3s is pinned in `server/setup.sh` and updated by hand. `dnf` does not know it.

1. Look up the newest version on the [releases page](https://github.com/k3s-io/k3s/releases) and
   read its notes.
2. **One minor version at a time:** from `v1.37` to `v1.38`, never straight to `v1.39`. Install the
   newest patch release of each. Do not go back to an older minor version.
3. Change `K3S_VERSION` in `server/setup.sh`, then continue as in [Change a setting](#change-a-setting).
4. `kubectl get nodes` shows the new version.

---

## Reboot

Security updates are installed automatically, but a new kernel only runs after a reboot. The server
never reboots on its own. Check **once a month**:

```bash
sudo dnf needs-restarting -r
```

If it says `Reboot is required`, reboot at a quiet time. All Apps are offline for a few minutes:

```bash
sudo reboot
```

Afterwards check the [existing server](#existing-server).

---

## k3s configuration

`server/k3s-config.yaml` becomes `/etc/rancher/k3s/config.yaml`:

| Setting                             | Why                                                                                     |
|-------------------------------------|-----------------------------------------------------------------------------------------|
| `disable: traefik`                  | Argo CD installs Traefik with its own values, the built-in one would conflict           |
| `default-local-storage-path`        | All volumes in one place, `/srv/caesarlabs/volumes`. Only applies to **new** volumes    |
| `system-reserved`, `kube-reserved`  | Keeps 0.5 CPU and 1 GiB of memory free for the OS and k3s                               |
| `eviction-hard`                     | Kubernetes stops single Pods before memory or disk run out and the whole server suffers |
| `container-log-max-*`               | At most 60 MB of logs per container on disk. Loki keeps the history                     |

Secrets are not encrypted in the k3s database on purpose: the key would be on the same disk.

---

## Troubleshooting

| Symptom                                        | Cause / fix                                                                                   |
|------------------------------------------------|-----------------------------------------------------------------------------------------------|
| `no SSH key found for a normal user`           | Do the [SSH key](#ssh-key) step first. The script would lock you out otherwise.                |
| `the clock does not sync`                      | `chronyc sources` shows no line with `^*`. DNS does not work on the server, or the router blocks UDP port 123. |
| Tokens fail with `token is not valid yet`      | The clock jumped back. Run `sudo systemctl restart k3s`.                                       |
| k3s does not start after the script            | `sudo journalctl -u k3s -n 50 --no-pager` shows the reason. If it is a kubelet option, delete the `kubelet-arg` block in `/etc/rancher/k3s/config.yaml` and restart k3s. Then fix it in Git. Keep `disable: traefik`, otherwise k3s installs its own Traefik. |
| SSH: `Permission denied (publickey)`           | Wrong user or key, check `~/.ssh/config`. Password login is off on purpose.                    |
| SSH or `kubectl` times out                     | Your address is not in `ADMIN_NETS`. On the road, turn on the VPN.                             |
| Locked out completely                          | Log in with keyboard and monitor. `/etc/ssh/sshd_config.d/00-hardening.conf` and `sudo firewall-cmd --list-all` are the places to look. |
| `kubectl` still talks to `127.0.0.1`           | The address in `~/.kube/config` was not replaced, or `KUBECONFIG` points to another file.      |
