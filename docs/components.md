# Component reference

Repository v2.1.1 · 12 December 2026 · Ubuntu Server 26.04 LTS

One section per component of the gateway. Each says what the component does,
where it comes from, who may reach it, and **what this repository changes from
the Ubuntu 26.04 package default**, with the reason. For the design, read
`ARCHITECTURE.md`; for every file, `docs/configuration.md`; for each
requirement and where it is met, `docs/traceability.md`.

**How the defaults were found.** Every "Ubuntu default" below was read from
the package itself, installed in a clean Ubuntu 26.04 root from archive
snapshot `20261212T000000Z`: the shipped files under `/etc`, the units under
`/usr/lib/systemd/system` and the drop-ins under `/usr/lib/sysctl.d`. Where a
value comes from the kernel or a program's built-in default and was not read
from a file, the table says so.

## Contents

1. [Summary](#1-summary)
2. [Service hardening compared](#2-service-hardening-compared)
3. [Network: netplan and sysctl](#3-network-netplan-and-sysctl)
4. [Firewall: nftables](#4-firewall-nftables)
5. [SSH](#5-ssh)
6. [Time: chrony](#6-time-chrony)
7. [Zigbee and Meshtastic: ser2net and udev](#7-zigbee-and-meshtastic-ser2net-and-udev)
8. [Thread border router: otbr-agent](#8-thread-border-router-otbr-agent)
9. [ADS-B: readsb, rtl_tcp and the DVB block](#9-ads-b-readsb-rtl_tcp-and-the-dvb-block)
10. [Metrics: node exporter and health collector](#10-metrics-node-exporter-and-health-collector)
11. [UPS: NUT secondary](#11-ups-nut-secondary)
12. [USB control: USBGuard and kernel modules](#12-usb-control-usbguard-and-kernel-modules)
13. [Base system: apt, zram, journald, motd](#13-base-system-apt-zram-journald-motd)

---

## 1. Summary

| Component | Package (26.04) | Listens on `GW_IP` | Allowed source | Runs as | Runbook |
|---|---|---|---|---|---|
| Zigbee bridge | `ser2net` 4.6.5-1 | TCP 6638 | `HAOS_IP` | dynamic user, group `dialout` | 13, 14 |
| Meshtastic bridge | `ser2net` 4.6.5-1 | TCP 4403 | `MESH_CLIENT_IP` | as above | 13, 14 |
| Thread border router | `otbr-agent` 2026.12.0+wyse2 (built here) | TCP 8081 (REST); UDP 5353 (mDNS); IPv6 routing to `wpan0` | REST: `HAOS_IP`. Forwarding: `HAOS_MAC` | root, network capabilities only | 15.1–15.3 |
| ADS-B decoder | `readsb` 3.16-2build1 | TCP 30005 (Beast), 30047 (JSON) | `APPS01_IP` | `readsb` | 15.4 |
| SDR I/Q server | `rtl-sdr` | TCP 1234, only when started by hand | a temporary rule | dynamic user, group `plugdev` | 15.4 |
| Metrics | `prometheus-node-exporter` 1.10.2-1 | TCP 9100 | `MON01_IP` | `prometheus` | 12 |
| Health collector | this repository | none | none | root | 12 |
| SSH | `openssh-server` 1:10.2p1 | TCP 22 | `MGMT_NET` | root | 8 |
| Time | `chrony` 4.8 | none (`port 0`, `cmdport 0`) | none | `_chrony` | 7 |
| UPS client | `nut-client` 2.8.4 | none (connects out to `ups-01`:3493) | none | root, then `nut` | 11 |
| USB control | `usbguard` 1.1.4 | none | none | root | 16 |
| Firewall | `nftables` 1.1.6 | none | none | oneshot | 9 |

Every radio service answers one consumer, enforced twice: by nftables on the
Wyse, and by the service itself (`remaddr` in ser2net) or the consumer's
Proxmox firewall (D-I13). Nothing listens on IPv6 except mDNS and the routed
Thread path.

## 2. Service hardening compared

`systemd-analyze security --offline=yes`, systemd 259, in the 26.04 root.
The score is systemd's own exposure estimate: 0 is fully confined, 10 is
unconfined. It is a heuristic that counts sandbox settings. It does not test
behaviour, and a low score does not prove a service is safe.

| Unit | Ubuntu unit as shipped | With this repository | Source of the change |
|---|---|---|---|
| `ser2net.service` | 9.4 UNSAFE | **1.9** OK | `ser2net.service.d/10-wyse.conf` |
| `readsb.service` | 9.0 UNSAFE | **2.1** OK | `readsb.service.d/10-wyse.conf` |
| `otbr-agent.service` | 9.4 UNSAFE | **4.0** OK (9.4 until runbook 15.3) | `otbr-agent.service.d/20-hardening.conf` |
| `rtl-tcp.service` | not packaged | **3.1** OK | `rtl-tcp.service` (this repository) |
| `chrony.service` | 3.7 OK | 3.7 OK | unchanged; Ubuntu ships it sandboxed |
| `usbguard.service` | 2.8 OK | 2.8 OK | unchanged; Ubuntu ships it sandboxed |
| `prometheus-node-exporter.service` | 9.0 UNSAFE | **2.0** OK | `prometheus-node-exporter.service.d/20-hardening.conf` (D-I24) |
| `nut-monitor.service` | 9.6 UNSAFE | **2.7** OK | `nut-monitor.service.d/20-hardening.conf` (D-I22) |
| `wyse-health.service` | not packaged | 9.2 UNSAFE | light sandbox by design (D-I8) |
| `ssh.service` | 9.4 UNSAFE | 9.4 UNSAFE | unchanged; an SSH daemon must be able to start root sessions |
| `nftables.service` | 9.4 UNSAFE | 9.4 UNSAFE | stop behaviour only; it must load kernel rules |

The main sandbox settings by service:

| Setting | ser2net | readsb | otbr-agent | rtl-tcp |
|---|---|---|---|---|
| User | `DynamicUser=yes` + `dialout` | `readsb` (package) | root | `DynamicUser=yes` + `plugdev` |
| `CapabilityBoundingSet` | empty | empty | `CAP_NET_ADMIN CAP_NET_RAW CAP_NET_BIND_SERVICE` | empty |
| `NoNewPrivileges` | yes | yes | yes | yes |
| `ProtectSystem` | strict | strict, `/run/readsb` writable | strict, `/run` writable, system subtrees of `/run` read-only (D-I14) | strict |
| `DevicePolicy` / `DeviceAllow` | closed / `char-ttyUSB`, `char-ttyACM` | closed / `char-usb_device` | closed / `/dev/net/tun`, `char-ttyACM`, `char-ttyUSB` | closed / `char-usb_device` |
| `RestrictAddressFamilies` | INET, INET6, UNIX | INET, INET6, UNIX, NETLINK | INET, INET6, UNIX, NETLINK | INET, INET6, UNIX, NETLINK |
| `ProtectKernelTunables` | yes | yes | **no**: the agent sets `wpan0` sysctls | yes |
| `SystemCallFilter` | `@system-service` | `@system-service` | none (untested; see D-I9) | `@system-service` |
| `MemoryDenyWriteExecute` | yes | yes | yes | yes |
| `MemoryMax` | 128M | 256M | 256M | 128M |

The two services sandboxed in v2.1.0:

| Setting | prometheus-node-exporter | nut-monitor |
|---|---|---|
| User | `prometheus` (package) | root parent, child drops to `nut` (`upsmon`'s own split) |
| `CapabilityBoundingSet` | empty | `CAP_SETUID CAP_SETGID CAP_DAC_READ_SEARCH` (drop to `nut`; read `upsmon.conf`) |
| `NoNewPrivileges` | yes | yes |
| `ProtectSystem` | strict | strict, `/run/nut` writable |
| `ProtectHome`, `PrivateTmp`, `PrivateDevices` | yes | yes |
| `ProtectClock` | **no**: the `timex` collector reads the clock state with `adjtimex` | yes |
| `RestrictAddressFamilies` | INET, INET6, UNIX, NETLINK | INET, INET6, UNIX, NETLINK |
| `SystemCallFilter` | `@system-service adjtimex` | `@system-service` |
| `MemoryDenyWriteExecute` | yes | yes |
| `MemoryMax` | 128M | 64M |

The integration test (`tests/integration/`) starts every unit in this section
except `otbr-agent` under systemd 259 with these settings, checks that systemd
ignores no line of them, and fails if an exposure score rises above its limit
(`tests/integration/exposure-limits.txt`).

**Open items C1 and C2** (node exporter and `nut-monitor` unsandboxed) were
found while writing this reference and are **closed in v2.1.0** by the two
drop-ins above (D-I24, D-I22). `nut-monitor`'s sandbox is proven on the Wyse
by T14.

---

## 3. Network: netplan and sysctl

**Purpose.** One wired interface on the HA/IoT VLAN with a DHCP reservation;
IPv4 never routed; IPv6 routed between the Thread mesh and the LAN for OTBR.

**Files.** `config/etc/netplan/60-wyse.yaml`, `config/etc/sysctl.d/60-wyse-gateway.conf`.

### Netplan

Checked by rendering both files with 26.04's `netplan generate` and reading
the networkd output.

| Setting | Ubuntu default (installer's `50-cloud-init.yaml`, netplan and networkd defaults) | This repository | Why |
|---|---|---|---|
| File | written by the installer | `60-wyse.yaml`; the installer's file moves to `/root/netplan-installer/` | The repository owns the network config |
| Addressing | `DHCP=ipv4` | `DHCP=ipv4`, `ClientIdentifier=mac` | Matches the Omada reservation |
| DHCPv6 | off (netplan default) | off, set explicitly | SLAAC is enough |
| Router advertisements | not set, so networkd **ignores RAs once IPv6 forwarding is on** | `accept-ra: true` → `IPv6AcceptRA=yes` | The Wyse must keep its SLAAC address and default route while it forwards (D-I3) |
| IPv6 privacy addresses | not set, so networkd's default `no` applies (`networkd.conf`). Ubuntu's `use_tempaddr = 2` (`55-ipv6-privacy.conf`) affects only links networkd does not manage | `ipv6-privacy: false`: same result, stated explicitly | A stable address for the router |
| Link-local | `LinkLocalAddressing=ipv6` (netplan default) | same, set explicitly | No 169.254 addresses |

### Sysctl

| Key | Ubuntu default | This repository | Why |
|---|---|---|---|
| `net.ipv4.ip_forward` | 0 (kernel) | 0 | Never route IPv4 |
| `net.ipv6.conf.all.forwarding` | 0 (kernel) | **1** | OTBR routes between `wpan0` and the LAN; nftables decides what passes |
| `kernel.kptr_restrict` | 1 (`55-kernel-hardening.conf`) | **2** | Hide kernel pointers from root as well |
| `kernel.dmesg_restrict` | not set in any sysctl file (kernel build default) | 1 | Pinned |
| `kernel.unprivileged_bpf_disabled` | not set in any sysctl file (kernel build default) | 1 | Pinned. 1 cannot be undone without a reboot |
| `fs.suid_dumpable` | not set in any sysctl file | 0 | No core dumps from setuid programs |
| `net.ipv4.conf.*.rp_filter` | **2**, loose (`55-network-security.conf`) | **1**, strict | One interface: strict reverse-path filtering costs nothing |
| `*.accept_redirects`, `*.secure_redirects`, `*.send_redirects` | not set (kernel defaults) | 0 | A gateway must not take or send redirects |
| `*.accept_source_route` | not set (kernel default) | 0 | |
| `*.log_martians` | not set (kernel default 0) | 1 | Log impossible source addresses |
| `icmp_echo_ignore_broadcasts`, `icmp_ignore_bogus_error_responses`, `tcp_syncookies` | not set (kernel default 1) | 1 | Pinned |

**Not set on purpose.** `accept_ra` in sysctl: networkd handles RAs itself
(D-I3). Interface sysctls for `wpan0`: the agent sets them.

**Check.** Runbook 6.1 and 6.2; T11.

---

## 4. Firewall: nftables

**Purpose.** Admit each service's one consumer, the management network and
the IPv6 link traffic OTBR needs; route only HAOS ↔ Thread.

**Files.** `config/etc/nftables.conf`, `config/etc/systemd/system/nftables.service.d/10-wyse-gw.conf`.

| Aspect | Ubuntu default | This repository | Why |
|---|---|---|---|
| Ruleset | `flush ruleset`, then an empty `table inet filter` that accepts everything | Own `table inet gw`: created if missing, deleted, redefined, in one transaction | Never flush other tools' tables (architecture §4) |
| Input policy | accept | **drop**, counted, with an `nft-in-drop` log of at most 5 lines a minute (D-I21) | Default deny |
| Forward policy | accept (IPv4 forwarding off anyway) | **drop**; IPv4 dropped outright; LAN → `wpan0` only from `HAOS_MAC`; `wpan0` → LAN only to addresses HAOS used (`haos6` set, 1-day timeout) | A border router must not route the VLAN into the mesh |
| Output policy | accept | accept | v1.1 §6.1. NUT and chrony connect out |
| `ExecStop` | `nft flush ruleset` | `nft delete table inet gw` | Stopping the service removes only this table |
| Variable names | n/a | lower case (`$haos_ip`); placeholders upper case | Filling placeholders must not rewrite variable names (D-I10) |

**Input rules, in order.** `lo`; established and related; invalid dropped;
ICMPv6 neighbour discovery, router discovery and MLD; IPv6 echo (5/s, D-I15);
DHCPv4 and DHCPv6 replies on the LAN; mDNS (UDP 5353) on the LAN; all ICMPv6
on `wpan0`; SSH from `MGMT_NET`; IPv4 echo from `MGMT_NET` and `ups-01` (5/s);
then one rule per radio service and its consumer.

**Behaviour to know.**

- Reloading recreates the table, so the learnt `haos6` set starts empty.
  Unsolicited Thread → HAOS traffic is dropped until HAOS next sends to the
  mesh. Reload in a window (runbook section 18).
- Apply with the 5-minute rollback timer (runbook 9).

**Check.** `nft -c` in `tools/validate-offline.sh`; T3, T6, T11.

---

## 5. SSH

**Purpose.** Key-only administration from MGMT, on the gateway address only.

**Files.** `config/etc/ssh/sshd_config.d/10-wyse-gateway.conf`.

| Setting | Ubuntu default | This repository | Why |
|---|---|---|---|
| Listener | `ssh.socket`: `0.0.0.0:22` and `[::]:22` | `ListenAddress GW_IP:22`; the socket generator turns it into `ListenStream=GW_IP:22` (`FreeBind=yes` kept) | Gateway address only, IPv4 only |
| Who may log in | everyone | `AllowUsers ADMIN_USER` | |
| Root login | `prohibit-password` (OpenSSH default) | `no` | |
| Authentication | public key, PAM; `KbdInteractiveAuthentication no` | `AuthenticationMethods publickey`; password and keyboard-interactive off | Keys only |
| Forwarding | TCP forwarding on; `X11Forwarding yes` in `sshd_config` | TCP, agent, stream-local and X11 forwarding off; no tunnels; `GatewayPorts no` | The Wyse must not become a pivot |
| Limits | `MaxAuthTries 6`, `LoginGraceTime 120` (OpenSSH defaults) | `MaxAuthTries 3`, `LoginGraceTime 30`, keepalive 300 s × 2 | |
| Logging | `INFO` | `VERBOSE` (records key fingerprints) | |
| Drop-in order | `Include` reads `sshd_config.d/*.conf` first, in name order; first value wins | `10-` prefix; runbook 8 moves every other drop-in aside | An installer drop-in cannot override policy (D-I17) |

**Planned.** `TrustedUserCAKeys` for the OpenBao SSH CA from phase 3
(design v1.1 §8); the line is in the file, commented out.

**Check.** `sshd -t` in the validator; runbook 8; T11.

---

## 6. Time: chrony

**Purpose.** Client of `ups-01` only; serves time to nobody.

**Files.** `config/etc/chrony/chrony.conf` (replaces Ubuntu's).

| Setting | Ubuntu default | This repository | Why |
|---|---|---|---|
| Sources | `sourcedir /etc/chrony/sources.d` (`ubuntu-ntp-pools.sources`: NTS pools), `sourcedir /run/chrony-dhcp` (DHCP servers), `confdir /etc/chrony/conf.d` (`ubuntu-nts.conf`) | `server UPS01_IP iburst` only; all three directives removed | One site time source (v1.1 §7, O4) |
| NTP server | off unless `allow` is set | `port 0` (explicit) | |
| Remote `chronyc` | `cmdport` 323 on localhost | `cmdport 0`; `sudo chronyc` still works over the Unix socket | |
| `keyfile`, `ntsdumpdir`, `logdir` | set | removed | No NTS or keys with a LAN source; logs go to the journal |
| `driftfile`, `maxupdateskew`, `rtcsync`, `makestep 1 3`, `leapseclist` | set | kept as Ubuntu has them | |
| Unit | sandboxed by Ubuntu (score 3.7) | unchanged | |

**Note.** The file needs chrony 4.8 (`leapseclist`); chrony 4.5 on Ubuntu
24.04 rejects it, so the validator reports a skip there.

**Check.** `chronyd -p` in the validator; runbook 7; T9.

---

## 7. Zigbee and Meshtastic: ser2net and udev

**Purpose.** Raw TCP bridges from the Zigbee coordinator and the Meshtastic
node to one consumer each.

**Files.** `config/etc/ser2net.yaml`, `config/etc/systemd/system/ser2net.service.d/10-wyse.conf`,
`config/etc/udev/rules.d/90-wyse-radios.rules`.

### ser2net configuration

| Aspect | Ubuntu default (`/etc/ser2net.yaml`) | This repository | Why |
|---|---|---|---|
| Connections | four samples: `localhost` 2000, 2001, 3000, 3001 on `/dev/ttyS0` and `ttyS1` | two: `GW_IP:6638` → `/dev/radio/zigbee`, `GW_IP:4403` → `/dev/radio/meshtastic` | |
| Protocol | telnet options (`telnet-brk-on-sync`) and a banner | raw TCP, no banner | ZHA and Meshtastic speak raw serial |
| Clients | `kickolduser: true`, no address check | `kickolduser: true`, `max-connections: 1`, `remaddr` = the consumer's address | One consumer per radio, checked again behind nftables (D-I4, D-I13) |
| Serial lock | uucp lock files in `/run/lock` | `serialdev(uucplock=false)` | ser2net is the only user; it then needs no write access to `/run/lock` |
| Line settings | `9600n81` / `19200n81`, `local` | Zigbee: `ZIGBEE_LINE` from ZHA; Meshtastic: `115200n81`; `local` | Raw TCP carries no line settings, so the bridge sets them |

### ser2net unit

| Setting | Ubuntu unit | Drop-in | Why |
|---|---|---|---|
| User | root | `DynamicUser=yes`, `SupplementaryGroups=dialout` | Least privilege |
| Restart | `Restart=no` | `on-failure`, 5 s | A crashed bridge comes back |
| PID file | `/run/ser2net.pid` | `/run/ser2net/ser2net.pid` (`RuntimeDirectory=ser2net`) | A dynamic user cannot write `/run` |
| Sandbox | none (9.4) | full (1.9), section 2 | |

### udev rules

Ubuntu names serial devices `ttyUSBn` and `ttyACMn` in plug order. The rules
add `/dev/radio/zigbee`, `/dev/radio/thread` and `/dev/radio/meshtastic`, matched
by USB vendor ID, product ID and serial, group `dialout`, mode 0660. If a radio
has no unique serial, the file shows the `ID_PATH` (port) form instead. The
RTL-SDR needs no rule: `librtlsdr0` ships `60-librtlsdr0.rules` (group
`plugdev`), and the `readsb` package puts its user in `plugdev`.

**Check.** yamllint and `udevadm verify` in the validator; runbook 13–14; T4, T7.

---

## 8. Thread border router: otbr-agent

**Purpose.** Drives the ESP32-C6 RCP over local spinel, leads the Thread mesh,
routes IPv6 between the mesh and the LAN, publishes services over mDNS, and
gives Home Assistant its REST API.

**Files.** `otbr/` (build), `config/etc/default/otbr-agent`,
`config/etc/systemd/system/otbr-agent.service.d/10-wyse.conf` and `20-hardening.conf`.

**Source.** Ubuntu 26.04 does not package OTBR (O2). The repository builds
`ot-br-posix` `v2026.12.0` (`5b0d7319`) off the device, in a pinned image from a
pinned archive snapshot. The package holds `/usr/sbin/otbr-agent`,
`/usr/sbin/ot-ctl`, the upstream unit and the licence texts of the parts
built into the programs (D-I32), and nothing under `/etc` (D-I1).
`otbr/README.md` has the build options.

Upstream values are what `script/setup` builds on Ubuntu at the pinned
commit: `script/_otbr`, `examples/platforms/ubuntu/default` and
`etc/cmake/options.cmake`.

| Aspect | Upstream `script/setup` on Ubuntu | This repository | Why |
|---|---|---|---|
| Installation | builds and installs on the host; changes sysctl, services and the firewall | `.deb` built elsewhere; nothing compiled on the Wyse | W4 |
| Web UI (`WEB_GUI`) | on | off | No authentication (D-I11) |
| REST API (`REST_API`) | on | on | Home Assistant's OTBR integration |
| D-Bus API | on | off; `ot-ctl` (root only) is the admin tool | D-I2, D-I11 |
| mDNS | OpenThread built-in | same | No extra daemon; Avahi is no longer supported |
| Border routing | on | on | |
| Backbone router | on | off | One border router |
| NAT64 | on | off | Thread devices get no IPv4 internet route |
| TREL | on (CMake default) | off | No Thread-over-Ethernet peer |
| DHCPv6 prefix delegation | off (no client) | off | |
| OTBR firewall (`FIREWALL`) | on | off; `OTBR_NFTABLES` off too | nftables `inet gw` is the only firewall |
| REST listener | `127.0.0.1:8081` (`realmain.cpp`) | `GW_IP:8081`; nftables admits HAOS only | HA connects from its VM. The API has no login and allows any web origin (`Access-Control-Allow-Origin: *`, a build constant), so that nftables rule is the only control in front of the Thread dataset |
| Infrastructure interface | `wlan0` (CMake default on Linux), written into the `/etc/default/otbr-agent` that setup installs | `-B LAN_IF` in this repository's `/etc/default/otbr-agent` | The package ships no `/etc/default` file, so the build's `OTBR_INFRA_IF_NAME=eth0` is never used (D-I1) |
| State | `/var/lib/thread` | same, through `StateDirectory=thread` | Holds the active dataset, network key included |
| Unit | `Requires=dbus.socket`, `Restart=on-failure` | kept; drop-ins add `network-online.target` ordering and the sandbox | D-I19 |
| Restart after SIGKILL | never (`RestartPreventExitStatus=SIGKILL`) | restarts: `10-wyse.conf` clears the list | An out-of-memory kill is a SIGKILL, and `MemoryMax=256M` makes one possible (D-I30) |

**Sandbox, applied last.** `20-hardening.conf` goes in only after T5 passes
without it (D-I9). It keeps the agent as root with three network
capabilities. It leaves `/proc/sys` writable because the agent sets `wpan0`
sysctls. It makes `/run` writable for `/run/openthread-wpan0.sock` and
`.lock`, paths fixed in the source, and keeps the system's subtrees of `/run`
read-only (D-I14). Ubuntu's own `chrony.service` uses the same
`ProtectSystem=strict` with `ReadWritePaths=/run` pairing.

**Secrets.** The Thread active dataset never goes on a command line. It is
loaded through the REST API from standard input (runbook 15.2, D-I16).

**Known flaws in the bundled libraries.** The REST server is built from
cpp-httplib 0.19.0 and cJSON 1.7.13, which Ubuntu's updates do not reach.
Four known flaws let a client on TCP 8081 exhaust the agent's memory. Only
`HAOS_IP` and the gateway itself can reach that port. The agent is killed at
256 MB and systemd starts it again after 5 s; Thread is down for that time.
`tools/sbom/grype.yaml` lists every finding and why it does or does not
apply (D-I30).

**Check.** `systemd-analyze verify`; the reproducible build (`otbr/SHA256SUMS`);
the weekly scan; the integration test's out-of-memory restart;
runbook 15.1–15.3; T5, T6, T10.

---

## 9. ADS-B: readsb, rtl_tcp and the DVB block

**Purpose.** Decode 1090 MHz on the Wyse; let `apps-01` pull Beast and JSON.

**Files.** `config/etc/default/readsb`, `config/etc/systemd/system/readsb.service.d/10-wyse.conf`,
`config/etc/systemd/system/rtl-tcp.service`, `config/etc/modprobe.d/wyse-gateway.conf` (DVB part).

### readsb options

| Option | Ubuntu default (`/etc/default/readsb`) | This repository | Why |
|---|---|---|---|
| Gain | `--gain -10` | `--gain auto` | readsb's own autogain; the 26.04 test run logged "autogain on" (`docs/validation.md`). Tune on site if reception is poor |
| Bind address | all addresses | `--net-bind-address GW_IP` | |
| Raw input | `--net-ri-port 30001` | `0` | **Input ports let anything on the VLAN inject aircraft** (D-I5) |
| Raw output | `--net-ro-port 30002` | `0` | Not used |
| SBS output | `--net-sbs-port 30003` | `0` | Not used |
| Beast input | `--net-bi-port 30004,30104` | `0` | As raw input |
| Beast output | `--net-bo-port 30005` | `30005` | `apps-01` |
| JSON positions | not set | `--net-json-port 30047` | `apps-01` (O3: the option exists in 3.16) |
| API port | not set | `--net-api-port 0` | Explicitly off |
| Receiver location | not set | `--lat LAT --lon LON`, two decimals | Local position decoding |
| Published location accuracy | `--json-location-accuracy 2` (exact) | `1` (rounded to two decimals, about 1 km) | Do not publish the house's location (v1.1 §5) |
| Range outline | `--range-outline-hours 24` | not set | No state worth keeping on the eMMC |

### readsb unit

The Ubuntu unit runs as user `readsb`, writes JSON to `/run/readsb` (tmpfs)
and restarts always. The drop-in adds `network-online.target` ordering (the
listener binds to `GW_IP`), `Conflicts=rtl-tcp.service`, and the sandbox in
section 2 (9.0 → 2.1).

### rtl_tcp

Not packaged as a service. `rtl-tcp.service` is this repository's: disabled,
bound to `GW_IP:1234`, a dynamic user in `plugdev`, sandboxed (3.1), and
`Conflicts=readsb.service`, so only one program owns the dongle. It also
needs a temporary nftables rule (runbook 15.4).

### DVB drivers

Ubuntu 26.04's `rtl-sdr` package ships no blacklist (checked). Without one,
the kernel's DVB-T driver claims the dongle first. The modprobe file blocks
`dvb_usb_rtl28xxu`, `rtl2832`, `rtl2832_sdr` and `rtl2830` with
`install … /bin/false` (D-I7).

**Check.** readsb 3.16 started with the rendered options (`docs/validation.md`);
runbook 15.4; T8.

---

## 10. Metrics: node exporter and health collector

**Files.** `config/etc/default/prometheus-node-exporter`,
`config/etc/systemd/system/prometheus-node-exporter.service.d/10-wyse.conf`
and `20-hardening.conf`, `health/` (collector, service, timer). Metric
reference: `health/README.md`.

### Node exporter

| Aspect | Ubuntu default | This repository | Why |
|---|---|---|---|
| Listener | `ARGS=""`: port 9100 on every address | `--web.listen-address=GW_IP:9100` | Gateway address; nftables admits `mon-01` only |
| Textfile collector | the package's built-in path | `--collector.textfile.directory=/var/lib/prometheus/node-exporter`, set explicitly | The health collector writes there |
| Extra collector timers | `prometheus-node-exporter-collectors` is a Recommends | not installed (`Install-Recommends "false"`) | Footprint (D-I12) |
| Ordering | none | `After=` and `Wants=network-online.target` | It binds to `GW_IP` |
| Sandbox | none | `20-hardening.conf`: no capabilities, read-only system, `@system-service` plus `adjtimex` (section 2) | It listens on the network (D-I24) |

### Health collector

Runs every 30 s from `wyse-health.timer`. It reads state only and never
connects to a radio port, because a test connection to ser2net would take
the session from the consumer (`kickolduser`). It writes `wyse.prom`
atomically and copies readsb's own `stats.prom` as `readsb.prom`. It runs as
root because it reads `ot-ctl`'s root-only socket and `/boot/efi`, and calls
the Livepatch snap (D-I8).

**Check.** shellcheck and `systemd-analyze verify` in the validator; the
textfile output parsed by the 26.04 node exporter (`node_textfile_scrape_error 0`); runbook 12.

---

## 11. UPS: NUT secondary

**Purpose.** Shut the Wyse down cleanly in a long power cut (W8).

**Files.** `config/etc/nut/nut.conf`, `config/etc/nut/upsmon.conf` (mode 0640 `root:nut`).

| Setting | Ubuntu default | This repository | Why |
|---|---|---|---|
| `MODE` | `none` | `netclient` | Only `upsmon` runs here |
| `MONITOR` | none | `ups@UPS01_IP 1 wyse NUT_PASSWORD secondary` | Secondary of `ups-01` |
| `SHUTDOWNCMD` | `/sbin/shutdown -h +0` | `/usr/sbin/shutdown -h +0` | Same program (merged `/usr`) |
| `MINSUPPLIES`, `POLLFREQ`, `POLLFREQALERT`, `HOSTSYNC`, `DEADTIME`, `FINALDELAY` | 1, 5, 5, 15, 15, 5 | same | |
| `POWERDOWNFLAG` | `/etc/killpower` | not set | Only the primary (`ups-01`) tells the UPS to cut power |
| `OFFDURATION`, `OVERDURATION`, `RBWARNTIME`, `NOCOMMWARNTIME`, `ALARMCRITICAL` | set in the packaged file | not set: `upsmon`'s built-in defaults apply (`upsmon.conf(5)`) | Shorter file; no behaviour the gateway relies on |

**Secret.** The NUT password is pasted into the file in an editor, never on a
command line (runbook 11, D-I16). It lives in the password manager.

**Check.** Runbook 11; T14 with `ups-01` test 2.

---

## 12. USB control: USBGuard and kernel modules

**Files.** `config/etc/usbguard/usbguard-daemon.conf`,
`config/etc/modprobe.d/wyse-gateway.conf`. The rules file
(`/etc/usbguard/rules.conf`) is generated on the device (runbook 16) and then
copied back into the repository.

### USBGuard daemon

| Setting | Ubuntu default | This repository | Why |
|---|---|---|---|
| `IPCAllowedGroups` | `root plugdev` | `root` | `readsb` is in `plugdev` for the SDR; it must not be able to authorise USB devices (D-I6) |
| Everything else (`ImplicitPolicyTarget=block`, `PresentDevicePolicy=apply-policy`, `InsertedDevicePolicy=apply-policy`, audit file) | as shown | unchanged | Ubuntu's defaults already block what the policy does not allow |

The policy comes from `usbguard generate-policy -p`: each device by ID, serial
and port, plus the internal hubs. Keyboards are blocked. A radio in its
bootloader, a replacement radio and a radio moved to another port are blocked
too (runbook section 18).

### Kernel modules

`install <module> /bin/false` blocks: the DVB drivers (section 9);
`cfg80211`, `mac80211`, `iwlwifi`, `bluetooth` and `btusb` (no wireless on a
wired gateway; also off in the BIOS); `usb_storage` and `uas` (no USB storage).
Ubuntu loads all of them on demand. Runbook 4.3 lists any other wireless driver
present, to add here.

**Check.** Runbook 6.3 (`modprobe -n -v`) and 16; T1.

---

## 13. Base system: apt, zram, journald, motd

| Area | File | Ubuntu default | This repository | Why |
|---|---|---|---|---|
| Automatic reboot | `apt.conf.d/52wyse-gateway` | `false` (commented default in `50unattended-upgrades`) | `false`, pinned | Livepatch covers high and critical kernel flaws; reboots are planned monthly |
| Old kernels | same | removed (default `true`) | `true`, pinned | eMMC space |
| Unused dependencies | same | kept (default `false`) | `false`, pinned | |
| Update origins | `50unattended-upgrades` | security, ESM Apps and ESM Infra pockets | unchanged | Already right for Ubuntu Pro |
| Recommends and Suggests | same | installed | **not installed** | Footprint; every needed package is named (D-I12) |
| Swap | `zram-generator.conf` | installer may create `/swap.img`; `systemd-zram-generator` default: zram0 at min(50% of RAM, 4 GiB) | no eMMC swap; zram0 at `ram / 2`, priority 100, set explicitly | eMMC wear and space |
| Journal | `journald.conf.d/90-wyse.conf` | persistent; size limited only by journald's percentage defaults | persistent, `SystemMaxUse=200M`, `SystemKeepFree=1G`, `MaxRetentionSec=3month` | Bounded on 8 GB eMMC |
| MOTD news | `default/motd-news` | `ENABLED=1` (from `motd-news-config`, which may be absent) | `ENABLED=0`; Pro `apt_news=false` (runbook 4.4) | No advertising fetches |
| Mounts | `/etc/fstab` (edited by the runbook) | installer default | `/` with `noatime`; `/tmp` on tmpfs, 256 MB, `nosuid,nodev` | eMMC wear |
| Removed packages | runbook 4.2 | `cloud-init`, `cloud-init-base`, `multipath-tools`, `open-iscsi` | purged; needed packages marked manual first | Not used on a radio gateway |

**Check.** Runbook 4; T13.
