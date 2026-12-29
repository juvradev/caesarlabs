#!/usr/bin/env bash
# Prepares a Rocky Linux server and installs k3s. Safe to run again,
# also used to apply config changes and k3s updates.
set -euo pipefail

K3S_VERSION="v1.37.4+k3s1"
# Home network and VPN
ADMIN_NETS=("192.168.2.0/24" "10.200.200.0/24")
DATA_DIR="/srv/caesarlabs"
TIMEZONE="Europe/Berlin"

cd "$(dirname "$0")"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: run this script as root" >&2
  exit 1
fi

# SSH only accepts keys afterwards, without one nobody could log in anymore
if ! grep -qs . /home/*/.ssh/authorized_keys; then
  echo "ERROR: no SSH key found for a normal user, run ssh-copy-id first" >&2
  exit 1
fi

echo "==> Packages"
packages=(tar chrony dnf-automatic firewalld policycoreutils-python-utils)
# Rocky 10 ships the netfilter modules k3s needs in an extra package
if [ "$(rpm -E '%{rhel}')" -ge 10 ]; then
  packages+=(kernel-modules-extra)
fi
dnf install -y "${packages[@]}"

echo "==> Time"
timedatectl set-timezone "$TIMEZONE"
install -m 0644 chrony.conf /etc/chrony.conf
systemctl enable chronyd
systemctl restart chronyd
# A clock that jumps later makes the tokens in the cluster invalid
if ! chronyc waitsync 12; then
  echo "ERROR: the clock does not sync, check: chronyc sources" >&2
  exit 1
fi

echo "==> Automatic updates"
install -m 0644 dnf-automatic.conf /etc/dnf/automatic.conf
systemctl enable --now dnf-automatic.timer

echo "==> SSH"
install -m 0600 sshd-hardening.conf /etc/ssh/sshd_config.d/00-hardening.conf
sshd -t
systemctl reload sshd

echo "==> Kernel settings"
install -m 0644 sysctl-inotify.conf /etc/sysctl.d/99-inotify.conf
sysctl -p /etc/sysctl.d/99-inotify.conf

echo "==> Data folders"
install -d -m 0700 "$DATA_DIR" "$DATA_DIR/volumes" "$DATA_DIR/backups"
semanage fcontext -a -t container_file_t "${DATA_DIR}(/.*)?" 2>/dev/null \
  || semanage fcontext -m -t container_file_t "${DATA_DIR}(/.*)?"
restorecon -R "$DATA_DIR"

echo "==> Firewall"
systemctl enable --now firewalld
# SSH and the Kubernetes API only from the home network and the VPN
for net in "${ADMIN_NETS[@]}"; do
  firewall-cmd --permanent --add-rich-rule="rule family=ipv4 source address=${net} service name=ssh accept"
  firewall-cmd --permanent --add-rich-rule="rule family=ipv4 source address=${net} port port=6443 protocol=tcp accept"
done
firewall-cmd --permanent --remove-service=ssh
firewall-cmd --permanent --remove-service=cockpit
# Pod and Service networks of k3s
firewall-cmd --permanent --zone=trusted --add-source=10.42.0.0/16
firewall-cmd --permanent --zone=trusted --add-source=10.43.0.0/16
firewall-cmd --reload

echo "==> k3s ${K3S_VERSION}"
install -D -m 0600 k3s-config.yaml /etc/rancher/k3s/config.yaml
installer=$(mktemp)
trap 'rm -f "$installer"' EXIT
curl -sfL "https://raw.githubusercontent.com/k3s-io/k3s/${K3S_VERSION/+/%2B}/install.sh" -o "$installer"
# The restart also applies changes in config.yaml, running Pods keep running
INSTALL_K3S_VERSION="$K3S_VERSION" INSTALL_K3S_FORCE_RESTART=true sh "$installer"

echo "==> Done"
/usr/local/bin/k3s --version
