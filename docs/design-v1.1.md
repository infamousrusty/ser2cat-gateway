# Wyse radio gateway — design v1.1

> **Public copy.** Addresses are documentation examples (RFC 5737), the
> Proxmox host and its guests are named by role, and the site's other
> documents are cited but not published. Nothing else in the agreed text is
> changed: decision D-I31 in `docs/decisions.md`.

| | |
|---|---|
| Version | 1.1, 8 December 2026 |
| Device | Dell Wyse 3040, `wyse-usb-gw-01`, Ubuntu Server 24.04 LTS + Ubuntu Pro (unchanged) |
| Supersedes | The design parts of pack v1.0 (its runbook; not published) |
| Builds on | Site documents, not published: the remote-serial note; the host rebuild plan (phase 5, ADS-B split, zones, tiers); the `ups-01` build notes (NTP, watchdog, alert gateway) |
| Status | Design for approval. Nothing applied. Pack v1.0 does not implement it yet |

## Summary

Four radios plug into the Wyse, which sits on one wired port in the HA/IoT VLAN. Each radio serves one named consumer, and the Proxmox host consumes nothing. Two owner decisions recorded in the rebuild plan change pack v1.0. First, the ESP32-C6 Thread RCP moves to the Wyse, with the OpenThread Border Router (OTBR) running there. Second, ADS-B is split so that `readsb` decodes on the Wyse and `apps-01` pulls Beast and JSON positions from it.

| Area | Pack v1.0 | v1.1 | Why |
|---|---|---|---|
| Thread | Not covered | RCP on the Wyse, `otbr-agent` on the Wyse; HA uses its REST API on 8081 | Owner decision (rebuild plan) |
| SDR | `rtl_tcp` on 1234, decoder undecided | `readsb` on the Wyse: Beast 30005 and JSON 30047, pulled by `apps-01`; `rtl_tcp` kept but disabled | Owner decision (ADS-B split) |
| Routing | Forwarding dropped, no IP forwarding | IPv6 forwarding between the Thread mesh and HAOS only; IPv4 forwarding stays off | A border router is a router |
| Placement | Not settled | One access port, untagged HA/IoT VLAN, no MGMT leg; SSH routed in from MGMT | Consumer zone (the remote-serial note); a compromised gateway must not sit in MGMT |
| Consumer addressing | IP or name | Gateway IP only | Zigbee and Thread survive DNS outages, the rebuild included |
| Time | Ubuntu default | chrony client of `ups-01` only | Site NTP source (`ups-01`) |
| Logs and metrics | Local journal | Local until phase 8, then TLS syslog and node exporter to `mon-01`; a health collector that never touches a radio port | Detect failure without kicking sessions |
| USB | Any device | USBGuard allow-list of the four radios | The Wyse is more exposed than the rack |
| CIS hardening | `usg fix` as is | `usg fix` with a tailoring file: IPv6 forwarding exception | CIS turns forwarding off, which would break Thread |
| Go-live | Phase 5 | Phase 0, before the hardware window (decision W1) | No USB passthrough left when the host is rebuilt |

## 1. Services

| Radio | Device path | Service | Listener (gateway IP only) | Consumer | Consumer setting |
|---|---|---|---|---|---|
| Zigbee coordinator | `/dev/radio/zigbee` | ser2net raw TCP | 6638 | `haos` (ZHA) | `socket://GW_IP:6638` |
| Thread RCP (ESP32-C6) | `/dev/radio/thread` | `otbr-agent` (local spinel) | REST 8081; IPv6 route into the mesh | `haos` (OTBR, Thread, Matter integrations) | `http://GW_IP:8081` |
| Meshtastic node | `/dev/radio/meshtastic` | ser2net raw TCP | 4403 | One named consumer (W2) | host `GW_IP` |
| Nooelec RTL-SDR | USB (libusb) | `readsb` | Beast 30005, JSON positions 30047 | `apps-01` (phase 12) | `beast_in GW_IP,30005` |
| Console cables (future) | `/dev/serial/by-id/…` | ser2net `ssl(clientauth)` | 7001+ | Named VM | As the remote-serial note (W7) |
| — | — | `rtl_tcp` | Disabled; `Conflicts=readsb.service` | Ad hoc only | — |

Each service accepts one connection, from one address. That address is enforced by nftables on the Wyse and by the consumer's Proxmox firewall.

**Why OTBR runs on the Wyse rather than in HA.** The alternative would carry spinel over ser2net to the HAOS add-on. That puts a timing-sensitive serial protocol on the network, the same class of risk Home Assistant warns about for Zigbee coordinators. With OTBR local, the radio link stays on USB, and the Thread mesh keeps its leader through outages of HA and of the Proxmox host. The cost is that the Wyse becomes an IPv6 router and stores the Thread network key (sections 6 and 9).

## 2. Placement and physical layout

- **Network.** One wired access port, untagged, in HA/IoT: the same layer-2 segment as `haos`. OTBR announces the route to the Thread mesh by router advertisement (Route Information Option) and publishes services by mDNS, and both are link-local, so `haos` and the Wyse must share the VLAN. Management stays out of band: SSH is routed from MGMT through an ACL, with no second VLAN on the Wyse.
- **Addressing.** DHCP reservation. Every consumer uses the gateway's IP, never its name.
- **IPv6.** Must be on in the VLAN and in HAOS. If no router advertises a prefix in the VLAN, OTBR advertises its own on-link ULA prefix, which is enough. HAOS accepts Route Information Options out of the box. If the Omada switch or gateway runs RA guard, ND inspection or MLD snooping on IoT ports, exempt the Wyse's port or test (T5); a community thread reports OTBR trouble on an Omada network.
- **USB ports.** Keep the 2.4 GHz radios (Zigbee, Thread) off the USB 3.0 port and away from each other.

| Port | Radio | Mounting |
|---|---|---|
| Rear USB 2.0 #1 | Zigbee coordinator | Extension cable of at least 1 m |
| Rear USB 2.0 #2 | Thread RCP | Extension of at least 1 m, at least 1 m from the Zigbee stick |
| Front USB 2.0 | Meshtastic node | 868 MHz antenna away from the ADS-B antenna |
| Front USB 3.0 | RTL-SDR | 1090 MHz, least affected by USB 3.0 noise |

- **Power.** Four radios leave the 5 V supply little headroom. T1 checks for over-current events and USB resets under load. Add a powered hub only if T1 fails.
- **Channels.** Zigbee and Thread both use 2.4 GHz 802.15.4. Record both channels and the nearby Wi-Fi channels. If they collide, move Thread with a pending dataset (devices follow it) and leave the Zigbee channel alone.

## 3. Software

| Component | Source | Notes |
|---|---|---|
| ser2net 4.6, socat, rtl-sdr, nftables, chrony, usbguard, prometheus-node-exporter, rsyslog, rsyslog-openssl | Ubuntu archive | |
| `readsb` (wiedehopf) | **Not in the 24.04 archive** (it reached Debian in October 2024) | CI builds the .deb from a pinned commit with upstream's own method (`dpkg-buildpackage -b -Prtlsdr`) |
| `otbr-agent` (ot-br-posix) | **No Ubuntu 24.04 package**; upstream's path is a source build | CI builds from a pinned commit: `INFRA_IF_NAME=<if> WEB_GUI=0 REST_API=1 FIREWALL=0 NAT64=0 DNS64=0 BACKBONE_ROUTER=0 BORDER_ROUTING=1`. `FIREWALL=0` keeps nftables the only firewall (OTBR's own uses iptables and ipset, and our ruleset's `flush` would erase it) |
| `wyse-radio-gateway` | This repo, v1.1 | Setup tool, units, udev, nftables, USBGuard policy, health collector |

Nothing is compiled on the gateway, so the device carries no toolchain. Packaging OTBR as a .deb is **untested**: its `script/setup` installs straight into the system, so the CI job must stage the install and ship what setup would create (unit, `/etc/default/otbr-agent`, sysctl). The fallback is to run setup on a disposable Ubuntu 24.04 VM and package from there.

## 4. Thread border router

- `/etc/default/otbr-agent`:

  ```
  OTBR_AGENT_OPTS="-I wpan0 -B <infra-if> --rest-listen-address <GW_IP> spinel+hdlc+uart:///dev/radio/thread?uart-baudrate=<from add-on>"
  ```

  REST listens on 127.0.0.1:8081 unless told otherwise. There is no `trel://` link, because this is the only border router.
- **Baud and flow control.** Copy them from today's OTBR add-on configuration. ESP32-C6 RCPs on the chip's native USB (`ttyACM`) have shown spinel timeouts after plug-in that never recover. If the board also has a UART-bridge port, use the one that works today in the VM.
- **Sysctl.** Set `net.ipv6.conf.all.forwarding=1` and keep `net.ipv4.ip_forward=0`. Set `accept-ra: true` explicitly in netplan for the infra interface, because enabling forwarding changes the default.
- **REST API.** It has no authentication, so anyone who reaches 8081 can read and change the dataset, network key included. It binds to the gateway IP, and nftables admits `haos` only.
- **Hardening drop-in (untested; remove any line that stops the agent).** `CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_RAW CAP_NET_BIND_SERVICE`, `ProtectSystem=strict`, `ReadWritePaths=/var/lib/thread`, `ProtectHome=yes`, `PrivateTmp=yes`, `DevicePolicy=closed`, `DeviceAllow=/dev/net/tun rw`, `DeviceAllow=/dev/radio/thread rw`.
- **Secrets.** `/var/lib/thread` holds the active dataset, which includes the network key (section 9).

## 5. ADS-B decoder

```
readsb --device-type rtlsdr --net --net-bind-address GW_IP \
  --net-bo-port 30005 --net-json-port 30047 \
  --net-bi-port 0 --net-ri-port 0 --net-ro-port 0 --net-sbs-port 0 --net-api-port 0 \
  --write-json /run/readsb --lat <2 dp> --lon <2 dp>
```

- **Every unused listener is set to 0.** Some builds open Beast and raw *input* ports by default, which would let anything in the VLAN inject aircraft.
- **eMMC wear.** JSON goes to `/run` (tmpfs) and there is no state file.
- **Location.** Latitude and longitude are rounded to two decimals (about 1 km): enough for local position decoding, without publishing the house's exact location in `receiver.json`.
- **Pull, not push.** `apps-01` connects in. The Wyse never opens a connection into APPS, which is reached only through the ingress. Beast and JSON travel as plain TCP; the data is public broadcast and read-only, and the flow is limited to one source (accepted risk).
- **Flag to confirm.** Check `--net-json-port` against `readsb --help` on the pinned build.

## 6. Firewall

### 6.1 Gateway (nftables)

The ruleset below passed `nft -c` with sample values, including the MAC match in the forward chain and the learnt-address set. The values are placeholders that the setup tool fills in.

```
flush ruleset
define LAN_IF = "<infra-if>"
define MGMT_NET = <cidr>;  define UPS01_IP = <ip>;  define HAOS_IP = <ip>
define HAOS_MAC = <mac>;   define MESH_CLIENT = <ip>
define APPS01_IP = <ip>;   define MON01_IP = <ip>

table inet gw {
    set haos6 { type ipv6_addr; flags dynamic, timeout; timeout 1d; }

    chain input {
        type filter hook input priority filter; policy drop;
        iif "lo" accept
        ct state established,related accept
        ct state invalid drop
        icmpv6 type { nd-router-solicit, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert,
                      mld-listener-query, mld-listener-report, mld2-listener-report, echo-request } accept
        iifname $LAN_IF udp dport 5353 accept                 # mDNS: OTBR publishing
        iifname "wpan0" meta l4proto ipv6-icmp accept          # OT core handles MLE, SRP, DNS-SD itself
        ip saddr $MGMT_NET tcp dport 22 accept
        ip saddr { $MGMT_NET, $UPS01_IP } icmp type echo-request limit rate 5/second accept
        ip saddr $HAOS_IP tcp dport { 6638, 8081 } accept
        ip saddr $MESH_CLIENT tcp dport 4403 accept
        ip saddr $APPS01_IP tcp dport { 30005, 30047 } accept
        ip saddr $MON01_IP tcp dport 9100 accept
        log prefix "nft-in-drop " limit rate 5/minute counter
    }

    chain forward {
        type filter hook forward priority filter; policy drop;
        ct state established,related accept
        ct state invalid drop
        meta nfproto ipv4 counter drop
        # LAN -> Thread: HAOS only, by MAC; remember the address it used
        iifname $LAN_IF oifname "wpan0" ether saddr $HAOS_MAC update @haos6 { ip6 saddr } accept
        # Thread -> LAN: only back to an address HAOS used (Matter reports after conntrack expiry)
        iifname "wpan0" oifname $LAN_IF ip6 daddr @haos6 accept
        log prefix "nft-fwd-drop " limit rate 5/minute counter
    }

    chain output { type filter hook output priority filter; policy accept; }
}
```

The learnt set solves one specific problem. Matter subscription reports can arrive after the UDP conntrack entry has expired, and HAOS's IPv6 address is not fixed. Thread devices can therefore reach only the address HAOS last used, never the rest of the VLAN. With NAT64 off, they also have no route to the internet.

### 6.2 Network flows (Omada ACLs and consumer Proxmox firewalls)

| # | From | To | Port | Purpose | Phase |
|---|---|---|---|---|---|
| F1 | `haos` | Wyse | TCP 6638, 8081 | Zigbee, OTBR REST | 0 |
| F2 | `haos` ↔ Thread mesh | via Wyse (same VLAN) | IPv6 UDP and ICMPv6; RA and mDNS from the Wyse | Matter over Thread | 0 |
| F3 | Meshtastic consumer | Wyse | TCP 4403 | Meshtastic API | 0 |
| F4 | `apps-01` (APPS) | Wyse | TCP 30005, 30047 | Beast, JSON positions | 12 |
| F5 | `mon-01` (SRV) | Wyse | TCP 9100 | Metrics | 8 |
| F6 | MGMT admin, `ups-01` | Wyse | TCP 22; ICMP | Admin; watchdog | 0 |
| F7 | Wyse | `ups-01` | UDP 123 | Time | 0 |
| F8 | Wyse | `adguard-01/02` | UDP/TCP 53 | DNS (the gateway itself, not its consumers) | 0 |
| F9 | Wyse | `mon-01` | TCP 6514 | Syslog over TLS | 8 |
| F10 | Wyse | Internet | TCP 443/80 | Ubuntu archive, ESM, Livepatch; this host only | 0 |

On the `haos` NIC (Proxmox firewall): allow in ICMPv6 router and neighbour advertisements and UDP 5353 from the Wyse, and UDP from the Thread OMR prefix. Record that prefix in the address plan after T5; OTBR generates it once and keeps it. Allow out to the Wyse on TCP 6638, 8081 and 4403 and to the OMR prefix. With `ndp` enabled, the default rules already pass neighbour discovery.

## 7. Time, logs, metrics and alerts

- **Time.** chrony with `server <ups-01 IP> iburst`, `port 0` and `cmdport 0` (client only); `systemd-timesyncd` removed.
- **Logs.** journald stays persistent and capped at 200 MB. Phases 0–7 keep logs local, which leaves `ups-01`'s list of TLS senders unchanged. From phase 8, rsyslog forwards RFC 5424 over TLS to `mon-01` on 6514. The forwarder verifies `mon-01`'s certificate but presents no client certificate (W6). `mon-01` identifies the Wyse by source address and ACL.
- **Metrics.** `prometheus-node-exporter` binds to the gateway IP on port 9100 with the textfile collector, and only `mon-01` scrapes it.
- **Health collector.** A systemd timer runs every 30 s and never connects to a radio port, so it cannot kick a session:

  | Metric | From |
  |---|---|
  | `wyse_radio_present{radio}` | `/dev/radio/*` and `lsusb` |
  | `wyse_consumer_connected{service}` | Established sockets in `ss`, counted on the gateway |
  | `wyse_readsb_messages_total` | `/run/readsb/stats.json` |
  | `wyse_otbr_role`, `wyse_otbr_neighbours` | `ot-ctl state`, `ot-ctl neighbor table` |

- **Alerts.** Rules on `mon-01` deliver through the alert gateway on `ups-01`:
  - Zigbee or Thread radio missing for 2 minutes: critical.
  - Consumer disconnected for 5 minutes: warning.
  - OTBR not leader or router for 5 minutes: critical.
  - `readsb` decoding nothing for 15 minutes: warning.
  - Disk above 80% full: warning.
  - Firewall drop surge: info.
  - Gatus on `ups-01` keeps its ICMP-only check.

  Together these tell apart a gateway that is reachable, a radio that is present, a port that is serving, a consumer that is attached and data that is flowing.

## 8. Hardening (changes from pack v1.0)

- **CIS with a tailoring file.** The CIS Level 1 server profile disables IP forwarding and router-advertisement acceptance (rule numbers vary by benchmark version). An untailored `usg fix` would cut the Thread route. Generate a tailoring file that exempts IPv6 forwarding and RA acceptance on the infra interface only, keep IPv4 forwarding disabled, and record the exception in the security hardening record. Rule IDs are still to be confirmed against the USG release.
- **USBGuard.** `ImplicitPolicyTarget=block`. The policy is generated after discovery, matching each radio's ID, serial and port, plus the internal hubs. Keyboards are blocked. The recovery path is SSH from MGMT, or the BIOS password followed by USB boot.
- **SSH.** Keys now, from MGMT only. From phase 3, the OpenBao SSH CA (`TrustedUserCAKeys`), like every other host. `ListenAddress` is the gateway IP.
- **Services.**
  - ser2net and `rtl_tcp`: as pack v1.0.
  - `readsb`: package user, `ProtectSystem=strict`, `ReadWritePaths=/run/readsb`, `DeviceAllow=char-usb_device rw`.
  - `otbr-agent`: section 4.
- **Unchanged from v1.0:** Ubuntu Pro (ESM, Livepatch), automatic security updates, the DVB driver blacklist, the journald cap, the BIOS password, PXE and USB boot off.

## 9. Secrets and backups

| Item | Where it lives | Backup |
|---|---|---|
| Zigbee network key and identifiers | The coordinator and the HA backup | Coordinator backup file to the offline kit, and to OpenBao KV from phase 3. Never in Git |
| Thread active dataset (network key) | `/var/lib/thread` on the Wyse; HA's Thread store | Dataset hex to the offline kit and OpenBao KV |
| Meshtastic channel keys | The node | `meshtastic --export-config` to the offline kit |
| Gateway configuration | Git (`wyse-radio-gateway`) | Git; no secrets |

There is no disk encryption (W5). There is no confirmed TPM, and an unattended boot is needed. Theft of the Wyse therefore exposes the Thread key. The response is to rotate the Thread network key with a pending dataset. The Zigbee key lives in the stick, so a stolen stick means a decision at the time about re-forming the Zigbee network.

## 10. Migration (recommended at phase 0, W1)

Moving the radios before the hardware window has three advantages:

- It removes both remaining USB passthroughs (the `haos` VM and the ADS-B container) before the host is rebuilt.
- The Zigbee coordinator and the Thread leader stay powered through the Proxmox host's downtime.
- At phase 5, the new `haos` is a plain restore with the same `socket://` and OTBR URLs.

**Before:** `ups-01` live (NTP). The Wyse built and passing T1–T3 without radios. Its port in HA/IoT. A full encrypted HA backup taken off the VM.

**M1–M2: Zigbee and Thread, in one HA outage window (about 30 minutes).**

1. Export the ZHA coordinator backup. Record the Thread dataset from an HA terminal: `curl -H 'Accept: text/plain' http://core-openthread-border-router:8081/node/dataset/active`. Copy today's add-on baud rate and flow control.
2. Stop the OTBR add-on and turn off start on boot. Keep it installed for rollback.
3. Shut down the `haos` VM. Record, then remove, both USB passthrough entries.
4. Plug both radios into the Wyse (section 2) and run `wyse-gateway-setup`. When `ot-ctl state` reads `disabled` (if not, run `ot-ctl thread stop`), run `ot-ctl dataset set active <hex>`, then `ot-ctl ifconfig up` and `ot-ctl thread start`. The state should reach `leader` within about 2 minutes.
5. Boot HAOS.
   - ZHA: reconfigure the current radio with the path `socket://GW_IP:6638` (no restore needed: same stick).
   - Thread: remove the add-on's OTBR entry, add the OpenThread Border Router integration with `http://GW_IP:8081`, set the network as preferred, and sync Thread credentials to the Android companion app.
6. Run T4 and T5.

Rollback for 14 days: shut down HAOS, move the radios back, restore the passthrough lines, start the add-on, and set the ZHA path back.

**M3 SDR.** Stop the ADS-B software in its Proxmox container and remove that container's USB passthrough. Move the dongle and start `readsb`. If the container's software accepts a Beast input, point it at `GW_IP:30005` until it retires; otherwise accept the gap (W3).

**M4 Meshtastic.** Export the node configuration, plug the node in, run T7.

**Phase 5.** The new `haos` VM keeps the old IP and NIC MAC, or `HAOS_MAC` is updated on the Wyse. IPv6 stays on, and the section 6.2 NIC rules apply.

## 11. Tests (replace pack v1.0 T1–T7)

| # | Test | Pass |
|---|---|---|
| T1 | Hardware | Four radios on their ports. No over-current or USB reset in `dmesg` after 30 minutes of SDR streaming plus a Meshtastic transmission. An unlisted USB stick is blocked |
| T2 | Listeners | `ss -tlnp`: 6638, 4403, 8081, 30005, 30047, 9100 and 22 bound to the gateway IP; nothing else except mDNS |
| T3 | Firewall | From a non-consumer host in the VLAN, every port times out. nftables drops these probes before ser2net sees them, so they never kick a live session. Only a probe from the consumer's own address can |
| T4 | Zigbee | Coordinator starts, existing devices answer, no re-pair; HA recovers alone after a Wyse reboot |
| T5 | Thread | `ot-ctl state` is `leader`. Extended PAN ID and network name match the export. HA shows the network as preferred. In HAOS, `ip -6 route` shows the OMR prefix via the Wyse's link-local address. Every Matter device toggles. After a Wyse reboot, devices answer within 5 minutes with no action in HA |
| T6 | Forward filter | A ping from a non-HAOS host to a Thread device's OMR address is dropped and logged as `nft-fwd-drop`; from HAOS it works |
| T7 | Meshtastic | `meshtastic --host GW_IP --info` from the consumer prints node and channels |
| T8 | ADS-B | From the consumer: Beast frames on 30005 and JSON lines on 30047. 30004 and 30001 closed. Message count rising |
| T9 | Observability | `chronyc tracking`: source `ups-01`, offset under 100 ms. Pulling the SDR raises a phone alert within 3 minutes (from phase 8) |
| T10 | Cold boot | Power off at the wall: every listener returns, Thread role restored, `readsb` decoding |
| T11 | CIS | `usg audit` with the tailoring file passes; IPv4 forwarding off |

## 12. Owner decisions

| # | Decision | Recommendation |
|---|---|---|
| W1 | Go-live: phase 0 or phase 5 | **Phase 0**, before the hardware window |
| W2 | Meshtastic consumer | HA as the standing consumer. The CLI only in maintenance windows, because it takes the session from HA |
| W3 | ADS-B between the old ADS-B container's retirement and `apps-01` (phase 12, after H2) | Accept the gap (Tier 2, low criticality), or point that container at the Wyse until it retires |
| W4 | Building `readsb` and `otbr-agent` | CI-built .debs from pinned commits; nothing compiled on the gateway |
| W5 | Disk encryption | None; risk accepted, with the key-rotation response |
| W6 | Syslog to `mon-01` | Server-authenticated TLS plus a source ACL, with no client certificate. This keeps the IoT zone without a path to OpenBao |
| W7 | TLS console ports | Only when a console device exists. Their client certificates need an IoT-to-OpenBao ACME flow, to be decided then |

## 13. Not yet verified

- Packaging OTBR as a .deb in CI, and the `otbr-agent` hardening drop-in.
- The ESP32-C6 RCP's stability on the Wyse's USB: replicate today's working port, baud and flow control.
- Omada RA guard and MLD snooping behaviour with OTBR (T5).
- `--net-json-port` on the pinned `readsb` commit; USG tailoring rule IDs.
- The nftables ruleset was checked with `nft -c` only, not under traffic (T3, T5, T6).

## 14. Corrections to other documents

| Document | Correction |
|---|---|
| Runbook of pack v1.0 (not published) | Superseded in design by this document. Pack v1.1 needed: Thread/OTBR, `readsb` instead of `rtl_tcp`, IPv6 forward chain, chrony, health collector, USBGuard, CIS tailoring. Its T2 note on kicking sessions applies only to probes from the consumer's own address |
| Remote-serial note (not published) | The Thread RCP is not served over the network; OTBR runs on the gateway, and HA uses REST on 8081 |
| Host rebuild plan (not published) | If W1 is accepted: the radio move goes into phase 0, and phase 5 has no radio step. The new `haos` keeps its IP and MAC. Dependency map: `mon-01` → Wyse 9100; `apps-01` → Wyse 30005 and 30047 |
| `ups-01` build notes (not published) | None: the ICMP-only check remains right |

## Sources

- [OpenThread Border Router: native install](https://openthread.io/guides/border-router/build-native); [ot-br-posix build options](https://docs.silabs.com/openthread/3.1.0/using-sl-coprocessors-with-openthread-border-router/04-build-and-installation-instructions-for-the-border-router-host) (FIREWALL, WEB_GUI, REST_API, NAT64)
- [OTBR on Ubuntu 24.04: no archive package; REST on 127.0.0.1:8081 by default; `--rest-listen-address`](https://ops-library.readthedocs.io/en/latest/howto/otbr_zbt2.html)
- [Home Assistant: OpenThread Border Router integration](https://www.home-assistant.io/integrations/otbr/) (plain HTTP REST URL, port 8081); [Thread integration](https://www.home-assistant.io/integrations/Thread/)
- [HA community: HAOS accepts RIOs out of the box; stale OMR prefix in RAs](https://community.home-assistant.io/t/slzb-on-device-otbr-ha-thread-nodes-unreachable-enetunreach-stale-omr-prefix-in-ras-solved/1019472)
- [HA community: OTBR issues on an Omada network](https://community.home-assistant.io/t/otbr-thread-issues-with-tplink-omada-network/1025798)
- [ESP32 forum: unstable OpenThread RCP over native USB](https://esp32.com/viewtopic.php?p=149921)
- [wiedehopf/readsb](https://github.com/wiedehopf/readsb) (Debian package build, Beast in/out); [readsb(1), Debian trixie](https://dyn.manpages.debian.org/trixie/readsb/readsb.1) (default input listeners); [Debian package tracker: readsb](https://tracker.debian.org/readsb); [ultrafeeder port list](https://github.com/sdr-enthusiasts/docker-adsb-ultrafeeder) (30047 JSON positions)
- [Home Assistant: Zigbee coordinators over serial proxies](https://www.home-assistant.io/integrations/zigbee/)
- Site documents, not published: the remote-serial note, the pack v1.0 runbook, the host rebuild plan, the `ups-01` build notes
