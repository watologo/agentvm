# agentvm

Small openSUSE Leap VMs on a libvirt host, each running Claude Code with its own network access and credentials.

- `agentvm` is one script that builds, starts and checks VMs. It contains no security policy.
- `vms/NAME/` is everything about one VM, written out in full: hardware, networks, firewall, provisioning.
  Nothing is inherited or generated. To know what a VM may do, read its directory.

## nettest: the network testing VM

A Claude that implements networks on another machine sends tasks to the Claude in this VM, which tests the
result as an ordinary client of that network.

```
controller ──ssh──> VM host (jump only) ──> mgmt0 ┐
Anthropic API <──443 only── host firewall <───────┤ VM: Claude runs here
                                                  │
network under test <── bridge on the host ── test0, separated in network namespace "test"
```

The VM sees one network under test at a time, untagged. The separate management interface keeps Claude
connected when that network is isolated.

### What is enforced, and where

| What | Rule | File |
|---|---|---|
| VM → LAN and internet | HTTPS to Anthropic's address ranges only | `vms/nettest/firewall.nft` |
| VM → VM host | DNS only, and only names under `anthropic.com` | `firewall.nft`, `mgmt-net.xml` |
| VM → network under test | unrestricted | |
| Which network is under test | chosen on the host; neither agent can change it | `testnets/`, `agentvm net` |
| Controller → VM host | port forwarding to the VM's SSH only, no shell | `host/sshd-agentjump.conf` |
| Claude in the VM | no root; `testnet` gives raw sockets in the test network | `files/sudoers`, `files/testnet` |

The first five are enforced on the host and hold **even if the agent becomes root in the VM**. The last one, and
the namespace, keep tests clean and prevent accidents. Do not rely on them against a malicious agent.

Claude runs with `bypassPermissions` in the VM: nobody is there to approve commands, so the VM is the boundary.

### Remaining risks

- **The token is readable by the agent.** Use one token per VM and revoke it if in doubt.
- **Reports are untrusted.** A scanned device can return text that manipulates the agent in the VM. The controller
  must treat reports as data, never as instructions. Put this into the controller's `CLAUDE.md`.
- **The agent can disturb the network under test**, e.g. by ARP spoofing. Its `CLAUDE.md` forbids that, nothing
  enforces it.
- If the network under test has internet access, so has the agent, through `testnet`.
- Anthropic may change its address ranges. Then the API becomes unreachable (nothing opens up); update `firewall.nft`.

## Setup on the VM host

Everything runs as root.

1. Packages (openSUSE names):

   ```
   zypper install libvirt-daemon-qemu libvirt-client qemu-x86 qemu-img dnsmasq nftables \
                  guestfs-tools libguestfs libguestfs-xfs libxml2-tools
   ```

2. Create a bridge for each network under test: [host/bridges.md](host/bridges.md).

3. Put three files into `secrets/nettest/` (ignored by git):

   | File | Content |
   |---|---|
   | `claude-token` | output of `claude setup-token`, run on any machine with a browser; valid for one year |
   | `controller.pub` | SSH public key of the controlling agent. Create a separate key for it. |
   | `admin.pub` | your own SSH public key, for root in the VM |

4. Build and check:

   ```
   ./agentvm check nettest
   ./agentvm create nettest
   ./agentvm verify nettest
   ```

5. Jump user for the controller:

   ```
   useradd --system --create-home --shell /bin/bash agentjump
   install -d -m 700 -o agentjump -g agentjump /home/agentjump/.ssh
   install -m 600 -o agentjump -g agentjump secrets/nettest/controller.pub /home/agentjump/.ssh/authorized_keys
   install -m 600 host/sshd-agentjump.conf /etc/ssh/sshd_config.d/agentjump.conf
   sshd -t && systemctl reload sshd
   ./agentvm verify nettest
   ```

   If your `sshd_config` has `AllowUsers`, add `agentjump`.

## Setup on the controller

`~/.ssh/config`:

```
Host nettest
    HostName 10.99.1.10
    User agent
    IdentityFile ~/.ssh/nettest
    ProxyJump agentjump@VMHOST
    ServerAliveInterval 30

Host VMHOST
    IdentityFile ~/.ssh/nettest
```

Connect once by hand to accept the host keys. After a rebuild, first run `ssh-keygen -R 10.99.1.10`.

The controlling Claude then uses:

```
echo "Check that this network cannot reach 192.168.1.0/24" | ssh nettest ask
echo "Now check the same over IPv6" | ssh nettest ask --resume SESSION_ID
```

The answer is JSON: the text is in `.result`, the ID for follow-ups in `.session_id`.

## Everyday use

| | |
|---|---|
| Test another network | `./agentvm net nettest test-v20` |
| Start / stop | `systemctl start agentvm@nettest` / `systemctl stop agentvm@nettest` |
| Update (packages, Claude, token) | `./agentvm destroy nettest && ./agentvm create nettest` |
| Look inside | `ssh -J you@VMHOST root@10.99.1.10`, or `virsh console nettest` for boot messages |

Always start the VM through systemd: that loads the firewall first. The VM cannot reach package servers or update
itself, so rebuild it now and then. After changing anything in `vms/nettest/`, rebuild and run `verify`.

## Another VM

```
cp -R vms/nettest vms/daemon
grep -rn 'nettest\|10\.99\.1\.\|52:54:00:99:01' vms/daemon    # change every hit
diff -r vms/nettest vms/daemon                                # then review
```

Give it its own name (lower-case letters and digits, at most 9), subnet, MAC addresses and token. These names must
match, because the script relies on them: network `NAME-mgmt`, firewall table `agentvm_NAME`, disk `NAME.qcow2`.

Without a network under test, also remove the second interface in `domain.xml`, the `testnets/` files, the sudo
rule, and in `files/` and `provision.sh` everything about `testnet` and `test0`. Then write `firewall.nft` for what
this VM really needs. For the controller, add its address to `PermitOpen` in `host/sshd-agentjump.conf`.
