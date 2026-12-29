# Server

Argo CD restores everything **inside** the cluster from Git. The server **below** it is set up by
`server/setup.sh`: it turns a fresh Rocky Linux into the machine this repository expects.

**New or reinstalled server?** Start with [install.md](install.md). This page covers what the script
does and how to look after a running server.

⚠️ **Nothing in `server/` is applied automatically.** A merged change only takes effect after you
copied the folder and ran the script.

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

## Change a setting

1. Change the file in `server/` on a branch, open a PR and merge it. Never edit the files on the
   server: the next run overwrites them.
2. On the laptop, copy the folder from an up-to-date `main`:

   ```bash
   git switch main && git pull
   scp -r server caesarlabs:
   ```

3. On the server, keep a second SSH connection open as a way back in, then run:

   ```bash
   sudo ~/server/setup.sh
   ```

4. Test a new SSH connection, then [check the server](#check-the-server).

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

Afterwards [check the server](#check-the-server).

---

## Check the server

Give it a few minutes after a restart. On the laptop:

| Command                              | Expected                              |
|--------------------------------------|---------------------------------------|
| `kubectl get nodes`                  | `Ready`                               |
| `kubectl -n argocd get applications` | All `Healthy`                         |
| `kubectl get pods -A`                | Every Pod is `Running` or `Completed` |

On the server:

```bash
timedatectl show -p NTPSynchronized                     # yes
systemctl list-timers dnf-automatic.timer               # next run is listed
sudo firewall-cmd --list-all                            # two rules per network, no ssh or cockpit service
sudo systemctl is-active k3s                            # active
```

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
| `no SSH key found for a normal user`           | Do the [SSH key](install.md#4-ssh-key) step first. The script would lock you out otherwise.                |
| `the clock does not sync`                      | `chronyc sources` shows no line with `^*`. DNS does not work on the server, or the router blocks UDP port 123. |
| Tokens fail with `token is not valid yet`      | The clock jumped back. Run `sudo systemctl restart k3s`.                                       |
| k3s does not start after the script            | `sudo journalctl -u k3s -n 50 --no-pager` shows the reason. If it is a kubelet option, delete the `kubelet-arg` block in `/etc/rancher/k3s/config.yaml` and restart k3s. Then fix it in Git. Keep `disable: traefik`, otherwise k3s installs its own Traefik. |
| SSH: `Permission denied (publickey)`           | Wrong user or key, check `~/.ssh/config`. Password login is off on purpose.                    |
| SSH or `kubectl` times out                     | Your address is not in `ADMIN_NETS`. On the road, turn on the VPN.                             |
| Locked out completely                          | Log in with keyboard and monitor. `/etc/ssh/sshd_config.d/00-hardening.conf` and `sudo firewall-cmd --list-all` are the places to look. |
| `kubectl` still talks to `127.0.0.1`           | The address in `~/.kube/config` was not replaced, or `KUBECONFIG` points to another file.      |
