# Guide: controlling network access with Cisco ISE

- [Context](#context)
- [TACACS+](#1-tacacs-who-can-administer-the-devices)
- [802.1X](#2-8021x-who-can-enter-the-network)
- [MAB](#3-mab-devices-without-8021x)
- [Dynamic VLAN and dACL](#4-dynamic-vlan-and-dacl-what-each-identity-can-reach)
- [Profiling](#5-profiling-recognizing-a-device-without-a-mac-list)
- [Load and verify](#load-and-verify)
- [Troubleshooting](#troubleshooting)

## Context

A company wants one place to decide who administers its network devices, who can connect, and what each person or device can reach. Cisco ISE takes these decisions. SW1 and R1 apply them.

![Topology](images/topology.svg)

| Node | Role | Address |
| --- | --- | --- |
| ISE | TACACS+ and RADIUS server | Gi0 192.168.1.55 (GUI), Gi1 10.10.10.10 (lab) |
| SW1 | Access switch, gateway of every VLAN | 10.10.10.1 |
| R1 | DHCP and DNS server, simulated web server | 10.10.10.254, Loopback0 10.10.100.1 |
| PC1 | Ubuntu, 802.1X with `wpa_supplicant` | DHCP, Gi1/0/3 |
| PRN1 | Alpine, simulated printer | DHCP, Gi1/0/4 |

| VLAN | Name | Network | Used by |
| --- | --- | --- | --- |
| 10 | INFRA | 10.10.10.0/24 | ISE, R1 |
| 20 | EMPLOYEES | 10.10.20.0/24 | alice |
| 30 | CONTRACTORS | 10.10.30.0/24 | bob |
| 40 | PRINTERS | 10.10.40.0/24 | PRN1 |
| 50 | DEFAULT | 10.10.50.0/24 | Access ports before any decision |

ISE has two interfaces. Its default gateway is on the LAN, so it needs a route to reach the lab:

```
interface GigabitEthernet 1
 ip address 10.10.10.10 255.255.255.0
 no shutdown
exit
ip route 10.10.0.0 255.255.0.0 gateway 10.10.10.1
```

## 1. TACACS+: who can administer the devices

**Problem.** Every device has its own local accounts. They are often shared, they all have full rights, and nothing records who typed what.

**Effect.** For each login and each command, the device asks ISE.

### On ISE

Enable **Device Admin Service** under Administration > System > Deployment. The rest is under Work Centers > Device Administration.

| Object | Content |
| --- | --- |
| Network devices | SW1 10.10.10.1/32 and R1 10.10.10.254/32, with the TACACS+ key |
| User groups | GRP_NETADMIN (netadmin), GRP_NETOPS (netops) |
| TACACS profile SHELL_15 | Default and maximum privilege 15 |
| Command set CMD_ADMIN | "Permit any command that is not listed below" checked, no command listed |
| Command set CMD_OPS | Box not checked. Permits `show`, `ping`, `traceroute`, `exit` |

Device Admin policy set `LAB_TACACS`:

| Rule | Condition | Command set | Profile |
| --- | --- | --- | --- |
| ADMIN | user group is GRP_NETADMIN | CMD_ADMIN | SHELL_15 |
| OPS | user group is GRP_NETOPS | CMD_OPS | SHELL_15 |
| Default | | DenyAllCommands | |

Both users get privilege 15. The command set makes the difference.

### On SW1 and R1: global commands

The whole block for SW1:

```
aaa new-model
!
username backupadmin privilege 15 secret <LOCAL_ADMIN_PASSWORD>
!
tacacs server ISE01
 address ipv4 10.10.10.10
 key <TACACS_KEY>
!
aaa group server tacacs+ ISE-TACACS
 server name ISE01
 ip tacacs source-interface Vlan10
!
aaa authentication login default group ISE-TACACS local
aaa authentication login CONSOLE none
aaa authorization config-commands
aaa authorization exec default group ISE-TACACS local if-authenticated
aaa authorization commands 1 default group ISE-TACACS if-authenticated
aaa authorization commands 15 default group ISE-TACACS if-authenticated
aaa accounting exec default start-stop group ISE-TACACS
aaa accounting commands 1 default start-stop group ISE-TACACS
aaa accounting commands 15 default start-stop group ISE-TACACS
```

R1 uses the same block with one difference: the source interface.

```
aaa group server tacacs+ ISE-TACACS
 server name ISE01
 ip tacacs source-interface Ethernet0/0
```

> Apply the [line commands](#on-sw1-and-r1-line-commands) before you close the console session. They keep the console open if ISE refuses you.

| Command | Purpose |
| --- | --- |
| `aaa new-model` | Enables AAA. Every other `aaa` command depends on it. |
| `username backupadmin ...` | Local account, used only when ISE does not answer. |
| `tacacs server ISE01` | Declares ISE: its address and the shared key, identical on both sides. |
| `aaa group server tacacs+ ISE-TACACS` | Groups the TACACS+ servers. The `aaa` commands point to this group. |
| `ip tacacs source-interface` | Makes the request come from the address declared in ISE. |
| `aaa authentication login default group ISE-TACACS local` | Checks the account with ISE. `local` is used only if ISE does not answer. |
| `aaa authentication login CONSOLE none` | List without authentication, applied to the console only. Lab only. |
| `aaa authorization exec default ...` | Applies the privilege level sent by ISE. |
| `aaa authorization commands 1` and `15` | Asks ISE about each command of these levels. |
| `aaa authorization config-commands` | Does the same in configuration mode. |
| `if-authenticated` | If ISE stops answering, lets a user who is already logged in continue. |
| `aaa accounting exec` and `commands` | Records sessions and commands in ISE. |

### On SW1 and R1: line commands

TACACS+ protects the access to the device itself, so nothing goes on the Ethernet ports. The commands go on the lines:

```
line con 0
 exec-timeout 0 0
 logging synchronous
 login authentication CONSOLE
line vty 0 4
 exec-timeout 0 0
 transport input ssh
```

| Command | Purpose |
| --- | --- |
| `line con 0` | The console port. |
| `login authentication CONSOLE` | Uses the `CONSOLE` list: no password. It is the way back in if ISE is misconfigured. Lab only. |
| `line vty 0 4` | The remote sessions. They have no `login authentication` command, so they use the `default` list and ask ISE. |
| `transport input ssh` | Accepts SSH and refuses Telnet. |
| `exec-timeout 0 0` | Never closes an idle session. Lab only. |
| `logging synchronous` | Keeps log messages from cutting the command being typed. |

### Test TACACS+

First check the key and the account without logging out:

```
SW1# test aaa group ISE-TACACS netadmin <PASSWORD> new-code
Sending password
User successfully authenticated

USER ATTRIBUTES

username             0   "netadmin"
reply-message        0   "Password:"
```

`show tacacs` must report `Server Status: Alive`. Then log in over SSH:

| Test | Expected result |
| --- | --- |
| netadmin: `configure terminal` | Accepted |
| netops: `show ip interface brief` | Accepted |
| netops: `configure terminal` | Refused, and visible in the Live Logs |
| Wrong password | Refused, with the reason in ISE |
| ISE unreachable, SSH with `backupadmin` | The local account works |

### If TACACS+ does not work

Start with Operations > TACACS > Live Logs in ISE. The Details icon gives the reason of a refusal.

| What you see | Likely cause | What to check |
| --- | --- | --- |
| Nothing in the Live Logs | Service disabled, or ISE unreachable | Device Admin Service, then `ping 10.10.10.10 source Vlan10` on SW1 |
| Unknown Network Device or AAA Client | Wrong address declared in ISE | Network device address and `ip tacacs source-interface` |
| Refused with the right password | Different key on each side | Shared Secret in ISE and `key` on the device |
| Accepted, but the prompt is `>` | Profile not received | `aaa authorization exec` and the rule shown in the Live Logs |
| `Command authorization failed` for netadmin | Wrong command set | Box checked in CMD_ADMIN, and the group of the user |
| netops can configure | Commands not sent to ISE | `aaa authorization commands` and `config-commands` |
| The local account is refused over SSH | Normal while ISE answers | `local` is used only if ISE is unreachable |

## 2. 802.1X: who can enter the network

**Problem.** An access port is open to anyone who plugs in a cable. The switch sees MAC addresses, never users.

**Effect.** The port stays closed until ISE accepts the user. PC1 (supplicant) speaks EAPOL to SW1 (authenticator), and SW1 speaks RADIUS to ISE (server).

### On ISE

- Add the RADIUS key to SW1, with CoA port 1700. Use a different key from the TACACS+ one.
- Create the groups Employees (alice) and Contractors (bob).
- Create the allowed protocols `PEAP_ONLY`: PEAP with EAP-MS-CHAPv2, nothing else.

Policy set `LAB_DOT1X`, condition `Wired_802.1X`, allowed protocols `PEAP_ONLY`, identity source Internal Users:

| Rule | Condition | Authorization profile |
| --- | --- | --- |
| EMPLOYEES | user group is Employees | AUTHZ_EMPLOYEES |
| CONTRACTORS | user group is Contractors | AUTHZ_CONTRACTORS |
| Default | | DenyAccess |

The profiles are described in section 4.

### On SW1: global commands

```
aaa new-model
!
radius server ISE01-RADIUS
 address ipv4 10.10.10.10 auth-port 1812 acct-port 1813
 key <RADIUS_KEY>
!
aaa group server radius ISE-RADIUS
 server name ISE01-RADIUS
 ip radius source-interface Vlan10
!
aaa authentication dot1x default group ISE-RADIUS
aaa authorization network default group ISE-RADIUS
aaa accounting dot1x default start-stop group ISE-RADIUS
!
dot1x system-auth-control
```

| Command | Purpose |
| --- | --- |
| `radius server ISE01-RADIUS` | Declares ISE: its address, the two RADIUS ports and the shared key. |
| `auth-port 1812 acct-port 1813` | 1812 for authentication and authorization, 1813 for accounting. |
| `aaa group server radius ISE-RADIUS` | Groups the RADIUS servers. The `aaa` commands point to this group. |
| `ip radius source-interface Vlan10` | Makes the request come from the address declared in ISE. |
| `aaa authentication dot1x default group ISE-RADIUS` | Sends endpoint authentication to ISE. MAB uses it too. |
| `aaa authorization network default group ISE-RADIUS` | Applies the VLAN and the dACL sent by ISE (section 4). |
| `aaa accounting dot1x default start-stop ...` | Reports the start and the end of each session. |
| `dot1x system-auth-control` | Enables 802.1X on the whole switch. Without it, the port commands do nothing. |

### On SW1: interface commands

On the port of PC1:

```
interface GigabitEthernet1/0/3
 description to PC1
 switchport mode access
 switchport access vlan 50
 authentication port-control auto
 authentication violation restrict
 dot1x pae authenticator
 dot1x timeout tx-period 5
 spanning-tree portfast
```

| Command | Purpose |
| --- | --- |
| `switchport mode access` | Required: 802.1X runs on an access port here, not on a dynamic one. |
| `switchport access vlan 50` | VLAN used when ISE does not send one. |
| `authentication port-control auto` | Opens the port only after ISE accepts. |
| `authentication violation restrict` | Ignores an unexpected MAC address instead of shutting the port down. |
| `dot1x pae authenticator` | Gives the port the authenticator role. |
| `dot1x timeout tx-period 5` | Waits 5 seconds between two EAPOL requests (30 by default). |
| `spanning-tree portfast` | Puts the port in forwarding state at once, so that the endpoint does not wait for spanning tree. |

To start safely, add `authentication open`: ISE decides, but a refused endpoint keeps its access. Remove it with `no authentication open` once the tests succeed.

### On PC1

PC1 needs the ISE certificate to check that it talks to the real server. Export the certificate used for EAP Authentication, without its private key, to `/etc/wpa_supplicant/ise.pem`. Copy `configs/PC1-wired.conf` to `/etc/wpa_supplicant/wired.conf`, then:

```
sudo wpa_supplicant -B -D wired -i ens2 -c /etc/wpa_supplicant/wired.conf
sudo networkctl reconfigure ens2
```

`wpa_supplicant` reads its file only when it starts. After a change, stop it with `sudo killall wpa_supplicant` and start it again.

### Test 802.1X

**Accepted.** alice with the right password, before the dynamic VLANs of section 4:

```
SW1# show authentication sessions interface GigabitEthernet1/0/3 details
            Interface:  GigabitEthernet1/0/3
          MAC Address:  5254.0066.2493
            User-Name:  alice
               Status:  Authorized
               Domain:  DATA
       Oper host mode:  single-host
     Oper control dir:  both
       Current Policy:  POLICY_Gi1/0/3

Method status list:
       Method           State
        dot1x           Authc Success
```

Read three lines: `User-Name` is the account, `Status: Authorized` means that the port is open, and `dot1x  Authc Success` gives the method.

**Refused.** alice with a wrong password:

```
SW1# show authentication sessions interface GigabitEthernet1/0/3 details
            Interface:  GigabitEthernet1/0/3
          MAC Address:  5254.0066.2493
            User-Name:  alice
               Status:  Unauthorized
               Domain:  DATA
      Restart timeout:  60s, Remaining: 38s

Method status list:
       Method           State
        dot1x           Stopped
```

SW1 tries again when `Restart timeout` reaches zero. To start at once, use `clear authentication sessions interface GigabitEthernet1/0/3`.

| PC1 | Port status | Network access |
| --- | --- | --- |
| alice or bob, right password | Authorized | Yes |
| alice, wrong password | Unauthorized | No |
| Unknown account | Unauthorized | No |
| `wpa_supplicant` stopped | Unauthorized. With MAB and profiling (sections 3 and 5): VLAN 50, DHCP only | No |

### If 802.1X does not work

Start with Operations > RADIUS > Live Logs in ISE.

| What you see | Likely cause | What to check |
| --- | --- | --- |
| No session on the port | 802.1X is not active | `dot1x system-auth-control` and `dot1x pae authenticator` |
| Nothing in the Live Logs | Wrong key or source address | `key` and `ip radius source-interface Vlan10` |
| User not found | Wrong identity source | Internal Users in the Authentication Policy |
| Wrong policy set | Order of the rows | `LAB_DOT1X` must be above Default |
| Certificate error on PC1 | Wrong certificate exported | The certificate used for EAP Authentication, and the content of `ise.pem` |
| `wpa_supplicant` sends nothing | Wrong driver | The `-D wired` option |
| New password, but the old result | File not read again | Restart `wpa_supplicant` |
| Refused at once after several failures | ISE may be rejecting a client that failed too often | Wait, or select the endpoint in Context Visibility > Endpoints and use Release Rejected |

## 3. MAB: devices without 802.1X

**Problem.** A printer has no supplicant. 802.1X alone would block it:

```
%DOT1X-5-FAIL: Authentication failed for client (5254.00f6.06d8) with reason (No Response from Client) on Interface Gi1/0/4
```

**Effect.** When nothing answers 802.1X, SW1 sends the MAC address to ISE as the identity.

### On SW1: global commands

MAB needs no global command of its own. It uses the RADIUS and AAA block of [section 2](#on-sw1-global-commands).

### On SW1: interface commands

On the port of PRN1. Gi1/0/3 gets the same `authentication` and `mab` commands, so that every access port is identical:

```
interface GigabitEthernet1/0/4
 description to PRN1
 switchport mode access
 switchport access vlan 50
 authentication order dot1x mab
 authentication priority dot1x mab
 authentication port-control auto
 authentication violation restrict
 mab
 dot1x pae authenticator
 dot1x timeout tx-period 5
 spanning-tree portfast
```

| Command | Purpose |
| --- | --- |
| `authentication order dot1x mab` | Tries 802.1X first, then MAB. |
| `authentication priority dot1x mab` | Lets 802.1X replace MAB if a supplicant answers later. |
| `mab` | Allows the fallback to the MAC address. |
| `dot1x timeout tx-period 5` | Three requests, 5 seconds apart: MAB starts after about 15 seconds. |

The other commands are explained in section 2.

Without `authentication event fail action next-method`, a user with a wrong password is refused and not retried with MAB.

A MAC address can be copied. MAB identifies a device but does not prove its identity, so its access must stay limited.

On ISE, policy set `LAB_MAB`, condition `Wired_MAB`, allowed protocols Default Network Access, identity source Internal Endpoints. Its rules are in section 5.

To start without profiling, put the MAC address of PRN1 in an endpoint identity group and use this group as the condition. Set "If User not found" to REJECT: an unknown MAC address is then refused.

### Test MAB

SW1 learns a MAC address when the device sends a frame. Force a DHCP request on PRN1:

```
sudo killall udhcpc
sudo udhcpc -i eth0 -b
```

After about 15 seconds:

```
SW1# show authentication sessions interface GigabitEthernet1/0/4 details
            Interface:  GigabitEthernet1/0/4
          MAC Address:  5254.00f6.06d8
         IPv4 Address:  10.10.40.11
            User-Name:  52-54-00-F6-06-D8
               Status:  Authorized
               Domain:  DATA
       Oper host mode:  single-host
     Oper control dir:  both
       Current Policy:  POLICY_Gi1/0/4

Server Policies:
              ACS ACL: xACSACLx-IP-DACL_PRINTERS-6b350f7e
           Vlan Group:  Vlan: 40

Method status list:
       Method           State
        dot1x           Stopped
          mab           Authc Success
```

The user name is the MAC address. `dot1x  Stopped` followed by `mab  Authc Success` shows the fallback. This output comes from the finished lab: the VLAN and the dACL are added in section 4.

| Test | Expected result |
| --- | --- |
| PRN1 sends traffic | Authorized, method `mab` |
| PC1 with alice | Authorized, method `dot1x` |
| Unknown MAC address, "If User not found" on REJECT | Unauthorized |
| Unknown MAC address, final policy of section 5 | Authorized in VLAN 50, DHCP only |

### If MAB does not work

| What you see | Likely cause | What to check |
| --- | --- | --- |
| No session on Gi1/0/4 | PRN1 sends nothing | Run `udhcpc` again on PRN1 |
| MAB takes much more than 15 seconds | Timer not applied | `show running-config interface GigabitEthernet1/0/4` |
| `mab` is missing from the method list | MAB not allowed on the port | `mab` and `authentication order dot1x mab` |
| Subject not found | Wrong identity source, or MAC address missing | Internal Endpoints, and the address in Context Visibility |
| Policy set Default is used | Order or condition | `LAB_MAB` above Default, with `Wired_MAB` |
| Default rule, access refused | PRN1 is not in the group | Static Group Assignment of the endpoint |

## 4. Dynamic VLAN and dACL: what each identity can reach

**Problem.** With a fixed VLAN per port, everyone on that port has the same rights.

**Effect.** ISE adds a VLAN and a downloadable ACL to its answer. SW1 applies them to the session. The interface configuration does not change.

| Authorization profile | VLAN | dACL |
| --- | --- | --- |
| AUTHZ_EMPLOYEES | 20 | none |
| AUTHZ_CONTRACTORS | 30 | [DACL_CONTRACTORS](configs/ise-dacl/DACL_CONTRACTORS.txt) |
| AUTHZ_PRINTERS | 40 | [DACL_PRINTERS](configs/ise-dacl/DACL_PRINTERS.txt) |
| AUTHZ_DISCOVERY | port VLAN | [DACL_DISCOVERY](configs/ise-dacl/DACL_DISCOVERY.txt) |

For example, a contractor gets DHCP, DNS and one web server:

```
permit udp any eq bootpc any eq bootps
permit udp any any eq domain
permit tcp any host 10.10.100.1 eq www
deny ip any any
```

### On SW1: global commands

```
aaa authorization network default group ISE-RADIUS
!
device-tracking policy IPDT-POLICY
 tracking enable
!
aaa server radius dynamic-author
 client 10.10.10.10 server-key <RADIUS_KEY>
 port 1700
```

| Command | Purpose |
| --- | --- |
| `aaa authorization network default group ISE-RADIUS` | Makes SW1 apply the VLAN and the dACL. Without it, they are ignored. |
| `device-tracking policy IPDT-POLICY` | Creates the policy that learns the IP address of each endpoint. |
| `tracking enable` | Checks that each learned address is still in use. |
| `aaa server radius dynamic-author` | Accepts Change of Authorization (CoA) requests from ISE during a session. |
| `client 10.10.10.10 server-key` | Accepts them only from ISE, with the RADIUS key. |
| `port 1700` | Must match the CoA port of the network device in ISE. |

The VLANs must exist on SW1 (`vlan 20`, `30`, `40`): ISE sends a number, it does not create the VLAN.

### On SW1: interface commands

One command is added to the two access ports:

```
interface range GigabitEthernet1/0/3 - 4
 device-tracking attach-policy IPDT-POLICY
```

| Command | Purpose |
| --- | --- |
| `device-tracking attach-policy IPDT-POLICY` | Learns the address of the endpoint on this port. SW1 needs it to apply the dACL. |

There is no VLAN and no ACL to add on the port: they come from ISE. The complete port, used for both PC1 and PRN1:

```
interface GigabitEthernet1/0/3
 description to PC1
 switchport mode access
 switchport access vlan 50
 device-tracking attach-policy IPDT-POLICY
 authentication order dot1x mab
 authentication priority dot1x mab
 authentication port-control auto
 authentication violation restrict
 mab
 dot1x pae authenticator
 dot1x timeout tx-period 5
 spanning-tree portfast
```

After a VLAN change, the endpoint keeps its old address until it sends a new DHCP request: `sudo networkctl reconfigure ens2` on PC1, `udhcpc` on PRN1.

### Test the VLAN and the dACL

With bob on PC1:

```
SW1# show authentication sessions interface GigabitEthernet1/0/3 details
            Interface:  GigabitEthernet1/0/3
          MAC Address:  5254.0066.2493
         IPv4 Address:  10.10.30.11
            User-Name:  bob
               Status:  Authorized
               Domain:  DATA

Server Policies:
           Vlan Group:  Vlan: 30
              ACS ACL: xACSACLx-IP-DACL_CONTRACTORS-6b350f6f

Method status list:
       Method           State
        dot1x           Authc Success

SW1# show ip access-lists
Extended IP access list xACSACLx-IP-DACL_CONTRACTORS-6b350f6f
    1 permit udp any eq bootpc any eq bootps
    2 permit udp any any eq domain
    3 permit tcp any host 10.10.100.1 eq www
    4 deny ip any any
```

Compared with section 2, `Server Policies` is no longer empty. The expected access of each identity is in [Load and verify](#load-and-verify).

### If the VLAN or the dACL does not work

| What you see | Likely cause | What to check |
| --- | --- | --- |
| Authenticated, but still in the old VLAN | SW1 ignores the attributes | `aaa authorization network`, then the Result section of the Live Log |
| Right VLAN, old address | The endpoint kept its lease | Request a new address |
| `IPv4 Address: Unknown` | The address was not learned | `device-tracking attach-policy` on the port, and traffic from the endpoint |
| dACL present, but nothing is blocked | dACL not tied to the endpoint | The `IPv4 Address` and `ACS ACL` lines of the session |
| Authorization fails | Invalid dACL or missing VLAN | Check DACL Syntax in ISE, and `show vlan brief` |
| CoA has no effect | Different key or port | `dynamic-author` and the CoA port in ISE |

## 5. Profiling: recognizing a device without a MAC list

**Problem.** Section 3 works only if someone maintains a list of MAC addresses.

**Effect.** ISE recognizes the printer from what it says in its DHCP request.

### On SW1: interface commands

SW1 sends every DHCP request to both servers. R1 answers, ISE only listens. The commands go on the gateway of each endpoint VLAN, not on the physical ports:

```
interface Vlan20
 ip helper-address 10.10.10.254
 ip helper-address 10.10.10.10
interface Vlan30
 ip helper-address 10.10.10.254
 ip helper-address 10.10.10.10
interface Vlan40
 ip helper-address 10.10.10.254
 ip helper-address 10.10.10.10
interface Vlan50
 ip helper-address 10.10.10.254
 ip helper-address 10.10.10.10
```

| Command | Purpose |
| --- | --- |
| `ip helper-address 10.10.10.254` | Relays the DHCP request to R1, which gives the address. |
| `ip helper-address 10.10.10.10` | Sends a copy to ISE, which reads the host name and the class. |

No global command is added. ISE changes the access with a CoA, already allowed by `dynamic-author` in section 4.

### On ISE

Enable the DHCP probe on GigabitEthernet 1 and the RADIUS probe. Set the profiler CoA type to Reauth.

Profiling policy `Lab_Printer`, minimum certainty factor 60:

| Condition | Points |
| --- | --- |
| DHCP `host-name` contains `PRN-LAB` | 30 |
| DHCP `dhcp-class-identifier` contains `LabPrinter` | 30 |

Both clues are needed. Final rules of `LAB_MAB`, with "If User not found" set to CONTINUE:

| Rule | Condition | Authorization profile |
| --- | --- | --- |
| PRINTERS | EndPoints:EndPointPolicy EQUALS Lab_Printer | AUTHZ_PRINTERS |
| Default | | AUTHZ_DISCOVERY |

An unknown device must be able to send a DHCP request, otherwise ISE has nothing to analyze. AUTHZ_DISCOVERY allows DHCP and nothing else.

### What happens when PRN1 connects

1. 802.1X times out, and SW1 tries MAB.
2. ISE does not know the device. It applies AUTHZ_DISCOVERY: VLAN 50, DHCP only.
3. PRN1 sends its DHCP request. ISE reads the two clues and reaches 60 points.
4. ISE sends a CoA. SW1 runs the authorization again.
5. The PRINTERS rule applies: VLAN 40 and DACL_PRINTERS.
6. PRN1 requests a new address and gets one in 10.10.40.0/24.

### Test profiling

Make PRN1 announce itself as a printer. Type the two commands one at a time:

```
sudo killall udhcpc
sudo udhcpc -i eth0 -b -x hostname:PRN-LAB -V LabPrinter
```

"No lease" is possible the first time: the VLAN changes during the request. Run both commands again to get an address in VLAN 40.

| Test | Expected result |
| --- | --- |
| Attributes of PRN1 in Context Visibility > Endpoints | `host-name` and `dhcp-class-identifier` are visible |
| Endpoint profile of PRN1 | `Lab_Printer` |
| Session on Gi1/0/4 | VLAN 40 and DACL_PRINTERS |
| Other DHCP values, after deleting the endpoint in ISE | Unknown device: VLAN 50, DHCP only |

### If profiling does not work

| What you see | Likely cause | What to check |
| --- | --- | --- |
| No DHCP attribute in ISE | ISE does not receive the copy | The second `ip helper-address`, and the DHCP probe on GigabitEthernet 1 |
| Attributes present, wrong profile | Fewer than 60 points | The exact values of the two conditions |
| The profile never changes | Profile assigned by hand | Static Assignment must be unchecked |
| Right profile, old access | No new authorization | CoA type Reauth, or clear the session on SW1 |
| PRN1 is refused before any DHCP | An unknown MAC address is rejected | "If User not found" on CONTINUE, and AUTHZ_DISCOVERY on the Default rule |
| Right VLAN, old address | The endpoint kept its lease | Run `udhcpc` again on PRN1 |

DHCP values can be imitated, just like a MAC address. The dACL limits what an impostor could reach.

## Load and verify

1. Replace the placeholders in `configs/`, or in the lab file before importing it: `<TACACS_KEY>`, `<RADIUS_KEY>`, `<LOCAL_ADMIN_PASSWORD>`, `<ALICE_PASSWORD>`.
2. In Cisco Modeling Labs, import `topology/ise-access-control.yaml`. It contains the final configuration of SW1 and R1.
3. Configure ISE by hand with the tables above. **Its configuration is not in the lab file.**
4. Install `wpasupplicant` on PC1 if it is missing. This needs temporary Internet access.

The ISE node uses a custom node definition named `ise_custom`. Change it in the YAML to match your own ISE image. Plan about 32 GB of RAM for ISE and 18 GB for SW1.

Both sessions on SW1, with bob on PC1:

```
SW1# show authentication sessions
Interface                MAC Address    Method  Domain  Status Fg  Session ID
Gi1/0/3                  5254.0066.2493 dot1x   DATA    Auth        ...
Gi1/0/4                  5254.00f6.06d8 mab     DATA    Auth        ...

Session count = 2
```

`Auth` is the short form of `Authorized`. A refused endpoint shows `Unauth`.

Expected results:

| Test | alice | bob | PRN1 |
| --- | --- | --- | --- |
| Address | 10.10.20.x | 10.10.30.x | 10.10.40.x |
| HTTP to 10.10.100.1 | yes | yes | no |
| SSH to 10.10.100.1 | yes | no | no |
| Ping 10.10.10.1 | yes | no | no |

| Test | On PC1 | On PRN1 |
| --- | --- | --- |
| Address | `ip -4 addr show ens2` | `ip -4 addr show eth0` |
| HTTP | `curl -m 10 http://10.10.100.1` | `wget -T 10 -O - http://10.10.100.1` |
| SSH | `nc -zv -w 5 10.10.100.1 22` | `nc -w 5 10.10.100.1 22` |
| Ping | `ping -c 3 10.10.10.1` | `ping -c 3 10.10.10.1` |

> R1 simulates the server with its Loopback0. The IOL image used here did not answer HTTP, so these results were obtained with a small Linux server at the same address, connected behind R1. If HTTP fails for alice too, do the same.

Other useful commands: `show ip access-lists`, `show device-tracking database`, `show tacacs`.

## Troubleshooting

Follow the request and stop at the first broken link:

1. **Network**: does `ping 10.10.10.10 source Vlan10` work on SW1?
2. **Switch**: does the port show a session and a method?
3. **Request**: does it appear in the ISE Live Logs? If not, check the key and the source interface.
4. **Policy**: which policy set and which rule matched?
5. **Result**: are the VLAN and the dACL visible in the session?

Then go to the table of the feature:

- [If TACACS+ does not work](#if-tacacs-does-not-work)
- [If 802.1X does not work](#if-8021x-does-not-work)
- [If MAB does not work](#if-mab-does-not-work)
- [If the VLAN or the dACL does not work](#if-the-vlan-or-the-dacl-does-not-work)
- [If profiling does not work](#if-profiling-does-not-work)
