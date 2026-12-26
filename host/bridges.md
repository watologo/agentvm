# Bridges for the networks under test

Each network under test needs a bridge on the VM host. The VM is plugged into it and sees plain untagged
Ethernet. VLAN tags are added and removed here on the host.

A bridge used only for tests gets **no address on the host**. Otherwise the VM can reach the host through it,
past the management firewall. `agentvm check` points this out.

Examples for NetworkManager, with `eth0` as the network card. Names have at most 15 characters.

## Tagged VLAN 20 arriving on eth0

```
nmcli con add type bridge con-name br-v20 ifname br-v20 bridge.stp no ipv4.method disabled ipv6.method disabled
nmcli con add type vlan con-name eth0.20 ifname eth0.20 dev eth0 id 20 master br-v20
nmcli con up br-v20 && nmcli con up eth0.20
```

`eth0` keeps its own address and stays the host's normal connection.

## A network card that carries just one network, untagged

```
nmcli con add type bridge con-name br-v30 ifname br-v30 bridge.stp no ipv4.method disabled ipv6.method disabled
nmcli con add type ethernet con-name eth1-br ifname eth1 master br-v30
nmcli con up br-v30 && nmcli con up eth1-br
```

This takes `eth1` away from its previous connection. **Do not do it to the card you are logged in through.**

## An existing host bridge, e.g. a local NAT network

Use its name as it is. The VM becomes a normal client there and can reach the host's address on that bridge.
That is fine if the host is part of what you want to test.

Do not put the test interface behind an additional libvirt NAT network. Scans would come from the host's
address, and ARP, DHCP and VLAN isolation could not be tested.

## Tell agentvm about it

One file per network in `vms/nettest/testnets/`. The files there are the complete list of allowed networks:

```
sed 's/test-lan/test-v20/; s/br-lan/br-v20/' vms/nettest/testnets/test-lan.xml > vms/nettest/testnets/test-v20.xml
agentvm net nettest test-v20
```

If you do not need `test-lan`, delete its file and put another network's name into `vms/nettest/domain.xml`.
