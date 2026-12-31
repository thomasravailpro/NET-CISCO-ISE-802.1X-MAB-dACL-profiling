# Cisco ISE: TACACS+, 802.1X, MAB, dynamic VLAN, dACL and profiling

Network access control with Cisco ISE 3.3, a Catalyst 9000v switch and an IOS XE router. ISE decides who administers the devices, who enters the network, and what each endpoint can reach.

![Topology](images/topology.svg)

| Identity | Method | VLAN | Access |
| --- | --- | --- | --- |
| alice (employee) | 802.1X, PEAP | 20 | Full access |
| bob (contractor) | 802.1X, PEAP | 30 | DHCP, DNS, HTTP to one server |
| PRN1 (printer) | MAB and profiling | 40 | DHCP, DNS, employee VLAN |
| Unknown device | MAB | 50 | DHCP only |
| netadmin | TACACS+ | | Every command |
| netops | TACACS+ | | `show`, `ping`, `traceroute`, `exit` |

- **[GUIDE.md](GUIDE.md)**: for each feature: the ISE policy, the full command blocks (global and interface) explained line by line, the tests with real outputs, and a troubleshooting table
- **[configs/](configs/)**: the final configuration of SW1 and R1, the PC1 supplicant, and the three dACLs
- **[topology/](topology/)**: the annotated lab file to import into Cisco Modeling Labs

Built in Cisco Modeling Labs 2.10 with ISE 3.3, Catalyst 9000v (IOS XE 17.15) and IOL XE 17.16.

> The files contain placeholders such as `<RADIUS_KEY>`. Replace them before use. This is a lab: the console has no password, and the default ISE certificate is used for PEAP.
