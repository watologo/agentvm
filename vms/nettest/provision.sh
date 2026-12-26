#!/bin/bash
# Runs once as root inside the image, at build time (virt-customize), with the build host's network.
# Input: /root/build/files (from this directory) and /root/build/secrets.
set -euo pipefail
src=/root/build/files
secrets=/root/build/secrets

# --- Packages. Claude Code comes from Anthropic's signed RPM repository.
rpm --import "$src/claude-code.asc"
cat > /etc/zypp/repos.d/claude-code.repo <<'EOF'
[claude-code]
name=Claude Code
baseurl=https://downloads.claude.ai/claude-code/rpm/stable
enabled=1
autorefresh=1
gpgcheck=1
EOF
zypper --non-interactive modifyrepo --enable openSUSE:repo-non-oss   # nmap
for try in 1 2 3; do    # a failed download must not end a long build
    ! zypper --non-interactive refresh || break
    [ $try -lt 3 ] || { echo "cannot load the package repositories" >&2; exit 1; }
    sleep 10
done
zypper --non-interactive install --no-recommends \
    claude-code git-core jq nmap arp-scan tcpdump mtr iperf bind-utils dhcpcd iputils iproute2 sudo
zypper clean --all

# --- First-boot helpers of the cloud image are not used: everything is set here.
touch /etc/cloud/cloud-init.disabled
systemctl mask jeos-firstboot.service dhcpcd.service

# --- Users: SSH keys only, no passwords.
passwd --lock root
useradd --create-home --shell /bin/bash agent
install -d -m 700 /root/.ssh
install -m 600 "$secrets/root_keys" /root/.ssh/authorized_keys
install -d -m 700 -o agent -g agent /home/agent/.ssh /home/agent/.config
install -d -m 755 -o agent -g agent /home/agent/work
install -m 600 -o agent -g agent "$secrets/controller.pub" /home/agent/.ssh/authorized_keys
install -m 600 -o agent -g agent "$secrets/claude-token" /home/agent/.config/claude-token
install -m 644 "$src/CLAUDE.md" /home/agent/work/CLAUDE.md
install -d /etc/ssh/sshd_config.d
install -m 600 "$src/sshd.conf" /etc/ssh/sshd_config.d/10-agentvm.conf

# --- Network: mgmt0 is static, test0 lives in its own namespace.
echo nettest > /etc/hostname
install -d /etc/systemd/network /etc/NetworkManager/conf.d /etc/netns/test
install -m 644 "$src/10-mgmt0.link" "$src/10-test0.link" /etc/systemd/network/
install -m 644 "$src/nm-agentvm.conf" /etc/NetworkManager/conf.d/10-agentvm.conf
install -m 600 "$src/mgmt0.nmconnection" /etc/NetworkManager/system-connections/
touch /etc/netns/test/resolv.conf
install -m 644 "$src/testnet.service" /etc/systemd/system/
systemctl enable NetworkManager.service sshd.service testnet.service

# --- Commands, and the complete sudo policy.
install -m 755 "$src/testnet" "$src/ask" /usr/local/bin/
install -m 755 "$src/testnet-daemon" /usr/local/sbin/
install -m 440 "$src/sudoers" /etc/sudoers
visudo -cqf /etc/sudoers

rm -rf /root/build
