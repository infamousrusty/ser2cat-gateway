# Requirements traceability

Repository v2.1.1 · 12 December 2026

Each requirement of the specification, where the repository meets it, how it
is checked, and its status. The specification is `ARCHITECTURE.md`
(architecture v2.0, "Arch" below), on top of `docs/design-v1.1.md` ("v1.1").
Decisions are in `docs/decisions.md`; per-file detail is in
`docs/configuration.md`; per-component differences from Ubuntu are in
`docs/components.md`.

## Status key

| Status | Meaning |
|---|---|
| **Met** | Implemented and checked offline (`docs/validation.md`) |
| **Met, device** | Implemented; only a test on the Wyse can prove it (the test is named) |
| **Departure** | Met by other means than the specification says; the decision is named |
| **Procedure** | A step the owner carries out; the runbook holds it, nothing in `config/` |
| **Deferred** | Belongs to a later phase of the network project; not in this repository yet |
| **Open** | Not met, or waiting on something outside the repository |

## 1. Platform and OS (Arch: summary, hardware, §3.2–3.3)

| # | Requirement | Where | Check | Status |
|---|---|---|---|---|
| P1 | Ubuntu Server 26.04 LTS, standard amd64 installer, minimised; never `amd64v3` | Runbook 0.6, 2 | Runbook 0.6 (signed `SHA256SUMS`), 3.2 | Procedure |
| P2 | BIOS: latest release, admin password, Secure Boot on, eMMC boot only after install, power on after AC loss | Runbook 1, 2 | Runbook 1 check; T10, T14 | Procedure |
| P3 | EFI fallback path works on the 3040 (O1) | Runbook 2 (installer shell); `wyse_efi_fallback_current` | Runbook 2, 12 | Met, device |
| P4 | GA kernel only, never HWE | Runbook 3.2 | Runbook 3.2 check | Procedure |
| P5 | Purge `cloud-init`, `multipath-tools`, `open-iscsi`, and `lxd-installer`, `modemmanager` if present | Runbook 4.1–4.2 | Runbook 4.2 check | Departure: `cloud-init-base` purged too, needed packages marked manual first (`docs/validation.md`) |
| P6 | Advertising off: `motd-news`, Pro `apt_news` | `default/motd-news`; runbook 4.4 | Runbook 4.4 check | Met |
| P7 | No eMMC swap; zram at 50% of RAM (O6) | `systemd/zram-generator.conf`; runbook 4.6 | `zram-generator` run (validation); T13 | Met |
| P8 | `/` with `noatime`; `/tmp` on tmpfs | Runbook 4.7 | Runbook 4.8 check | Procedure |
| P9 | Pro attached without a token on the command line | Runbook 5 (`pro attach`, code flow) | Runbook 5 | Procedure |
| P10 | `esm-infra`, `esm-apps`, `livepatch` enabled; `snapd` kept with `refresh.retain=2` and a refresh window | Runbook 5 | T12 | Met, device (T12) |
| P11 | MOK import only if Livepatch reports a signing problem (O5) | Runbook 5 | T12 | Met, device (T12) |
| P12 | `unattended-upgrades` with Ubuntu's stock origins; `Automatic-Reboot "false"` | `apt.conf.d/52wyse-gateway` | `apt-config dump` (validation); runbook 4.5 | Met |
| P13 | No automatic reboot; one planned reboot a month or when Livepatch coverage ends; collector exports `reboot_required` and Livepatch state | `52wyse-gateway`; `wyse_reboot_required`, `wyse_livepatch_info`; runbook 18 | Collector run (validation); T12 | Met (Livepatch JSON field names: device, T12) |
| P14 | Install no recommended packages | `52wyse-gateway` | `apt-config dump` | Departure: added (D-I12) |

## 2. Packages and builds (Arch §3.1, §3.4; W4)

| # | Requirement | Where | Check | Status |
|---|---|---|---|---|
| B1 | `readsb` from the 26.04 archive | Runbook 15.4 | Archive index: 3.16-2build1 | Met |
| B2 | OTBR from the archive if packaged, else built off the device from a pinned commit (O2) | `otbr/` | Archive indexes: not packaged; tag `v2026.12.0` = `5b0d7319` upstream | Met |
| B3 | Build options per v1.1 §3, names confirmed against the pinned commit | `otbr/build-in-container.sh`, `otbr/README.md` | Source read | Departure: `DNS64` no longer exists; mDNS built in, D-Bus and TREL off (D-I2) |
| B4 | Package ships binaries, unit, `/etc/default/otbr-agent` and the sysctl drop-in | `otbr/` | `dpkg-deb --contents` | Departure: binaries and unit only; site files from `config/` (D-I1) |
| B5 | Record the commit, build flags and SHA-256 | `otbr/PINNED`, `otbr/SHA256SUMS`, `build-record.txt` | Two pinned builds, same SHA-256 | Met (D-I18) |
| B6 | Build works on any Linux host with a container runtime, and moves to Forgejo CI later | `otbr/README.md`; `.github/workflows/otbr.yml` | The pinned container path run with Docker: same SHA-256 (`otbr/SHA256SUMS`); repeated by CI | Met, device (owner's build, runbook 0.4) |
| B7 | Nothing compiled on the gateway | Runbook | No toolchain installed by any step | Met |

## 3. Network, power and flows (Arch: hardware, power and network; v1.1 §2, §6.2)

| # | Requirement | Where | Check | Status |
|---|---|---|---|---|
| N1 | One untagged access port in HA/IoT; DHCP reservation; consumers use the IP | Runbook 0.2; `netplan/60-wyse.yaml` | Runbook 6.1 check | Met, device |
| N2 | IPv6 on; RAs accepted on the LAN while forwarding | `60-wyse.yaml` (`accept-ra: true`) | `netplan get`, `libnetplan` (validation); runbook 6.2 | Departure: networkd, not `accept_ra=2` (D-I3) |
| N3 | Flows F1–F11 in Omada ACLs and consumer Proxmox firewalls | Runbook 0.2, 0.3; migration M1 step 5 | Runbook 0.2 check; T3, T6 | Procedure |
| N4 | RA guard, ND inspection and MLD snooping exempted or tested (O8) | Runbook 0.2 | T5 | Open (device, O8) |
| N5 | W8: on the UPS as NUT secondary of `ups-01`; third NUT user and firewall rule on `ups-01` | `nut/nut.conf`, `nut/upsmon.conf`; runbook 0.3, 11 | T14 | Met, device (T14) |
| N6 | DNS on AdGuard; nothing on the serving path uses DNS | All listeners and consumers use addresses | Review | Met |

## 4. Services (Arch §3.1; v1.1 §1, §4, §5)

| # | Requirement | Where | Check | Status |
|---|---|---|---|---|
| S1 | Each service listens on `GW_IP` only and accepts one consumer | ser2net, otbr-agent, readsb, node exporter configs; nftables | ser2net and readsb started on loopback (validation); T2, T3 | Met, device (T2, T3) |
| S2 | ser2net: raw TCP, `kickolduser`, one connection | `ser2net.yaml` | ser2net 4.6.5 run (validation) | Met; also `remaddr` per port (D-I4) |
| S3 | Zigbee on 6638 for HAOS | `ser2net.yaml`, nftables | T4 | Met, device (T4) |
| S4 | Meshtastic on 4403 for one consumer (W2) | `ser2net.yaml`, nftables | T7 | Met, device (T7) |
| S5 | Stable radio names `/dev/radio/*` | `udev/rules.d/90-wyse-radios.rules` | `udevadm verify`; runbook 13.2 | Met, device |
| S6 | OTBR: `-I wpan0 -B <if>`, REST on `GW_IP:8081`, baud and flow control from the add-on, no `trel://` | `default/otbr-agent` | Options accepted by the built agent (validation) | Met |
| S7 | OTBR leads the mesh; HAOS routes to it through the Wyse | runbook 15.2; migration M2 | T5 | Met, device (T5) |
| S8 | readsb: Beast 30005 and JSON 30047 only; every other listener 0; JSON on tmpfs; location to two decimals | `default/readsb` | readsb 3.16 run (validation) | Met (D-I5) |
| S9 | `rtl_tcp` disabled, `Conflicts=readsb.service` | `systemd/system/rtl-tcp.service`; readsb drop-in | `systemd-analyze verify` | Met |
| S10 | Node exporter on `GW_IP:9100` with the textfile collector, scraped by `mon-01` only | `default/prometheus-node-exporter`; nftables | Textfile parsed (validation) | Met |

## 5. Time, storage and logs (Arch §3.5; v1.1 §7)

| # | Requirement | Where | Check | Status |
|---|---|---|---|---|
| T-1 | chrony client of `ups-01` only, `port 0`, `cmdport 0`; every Ubuntu default source removed (O4) | `chrony/chrony.conf` | `chronyd -p` (chrony 4.8); T9 | Met |
| T-2 | `systemd-timesyncd` absent | Runbook 7 | Runbook 7 | Procedure |
| T-3 | journald persistent, `SystemMaxUse=200M` | `systemd/journald.conf.d/90-wyse.conf` | Runbook 10; T13 | Met |
| T-4 | readsb writes JSON to `/run/readsb`; no state file | Ubuntu unit; `default/readsb` | readsb run (validation) | Met |
| T-5 | Logs local until phase 8, then RFC 5424 over TLS to `mon-01`:6514, server-authenticated, no client certificate (W6) | — | — | **Deferred** (phase 8): no `rsyslog` configuration in this repository yet |

## 6. Hardening (Arch: hardening, firewall and secrets; v1.1 §8)

| # | Requirement | Where | Check | Status |
|---|---|---|---|---|
| H1 | SSH: keys only, `ListenAddress GW_IP`, `AllowUsers`, no root, no forwarding; MGMT only | `ssh/sshd_config.d/10-wyse-gateway.conf`; nftables | `sshd -t`, `sshd -T` (OpenSSH 10.2); runbook 8; T11 | Met (D-I17) |
| H2 | OpenBao SSH CA (`TrustedUserCAKeys`) from phase 3 | Commented line in the SSH drop-in | — | **Deferred** (phase 3) |
| H3 | `sudo` asks for a password | Ubuntu default, unchanged | T11 | Met |
| H4 | USBGuard: implicit block; policy by ID, serial and port plus hubs; keyboards blocked | `usbguard/usbguard-daemon.conf`; runbook 16 | Runbook 16 check; T1 | Met, device (D-I6) |
| H5 | sysctl: IPv4 forwarding off, IPv6 on; `kptr_restrict=2`, `dmesg_restrict=1`, `unprivileged_bpf_disabled=1`, `suid_dumpable=0`; no redirects or source routing; `log_martians=1` | `sysctl.d/60-wyse-gateway.conf` | Runbook 6.2; T11 | Met; RA acceptance by networkd (D-I3) |
| H6 | DVB drivers blocked (check whether `rtl-sdr` ships a blacklist); Wi-Fi and Bluetooth off or blocked | `modprobe.d/wyse-gateway.conf` | Package checked: no blacklist; runbook 6.3 | Met (D-I7); USB storage blocked too |
| H7 | Sandbox drop-ins for ser2net, readsb, otbr-agent | `systemd/system/*.service.d/` | `systemd-analyze verify`; exposure 1.9, 2.1, 4.0 (`docs/components.md`); integration test: ser2net and readsb start and serve under their sandboxes; a stand-in with otbr-agent's restart settings comes back after an out-of-memory kill | Met; otbr-agent sandbox last (D-I9, D-I14). Its memory limit needed upstream's no-restart-after-SIGKILL setting cleared (D-I30) |
| H8 | AppArmor enforcing | Ubuntu default, unchanged | T11 (`aa-status`) | Met, device (T11) |
| H9 | Only the listed services run | Runbook | T11 | Met, device (T11) |
| H10 | `usg audit cis_level1_server` with a tailoring file, once a 26.04 profile exists | — | T11 | **Open**: no USG CIS profile for 26.04 as of December 2026 |
| H11 | Node exporter and NUT monitor sandboxed | `prometheus-node-exporter.service.d/20-hardening.conf`, `nut-monitor.service.d/20-hardening.conf` | Exposure 2.0 and 2.7; integration test: scrapes answered, and a forced UPS shutdown powers the gateway container off | Met, device (T14) for `nut-monitor`. Added: not in the specification (D-I22, D-I24) |

## 7. Firewall (Arch: firewall; v1.1 §6.1)

| # | Requirement | Where | Check | Status |
|---|---|---|---|---|
| F-1 | Own table `inet gw`, created, deleted, redefined; never `flush ruleset` | `nftables.conf` | `nft -c`; load, reload, delete in a namespace (validation) | Met |
| F-2 | `nftables.service` stop deletes only `inet gw` | `nftables.service.d/10-wyse-gw.conf` | `systemd-analyze verify` | Met |
| F-3 | Apply with a 5-minute rollback timer | Runbook 9 | Runbook 9 | Procedure |
| F-4 | Output policy accept | `nftables.conf` | `nft -c` | Met |
| F-5 | Input and forward rules of v1.1 §6.1 | `nftables.conf` | `nft -c`; integration test (every port from an allowed and a disallowed address); T3, T6 | Met, with four differences: lower-case variables (D-I10); IPv6 echo rate-limited (D-I15); DHCP reply rules added (D-I20); drop rules count first and log last (D-I21) |
| F-6 | Dropped packets are logged at a limited rate and counted | `nftables.conf`; `wyse_firewall_dropped_packets_total` | Integration test: 60 packets raise the counter by 60 and log at most 5 lines; T3 | Met (D-I21, D-I25) |

## 8. Secrets (Arch: secrets; v1.1 §9)

| # | Requirement | Where | Check | Status |
|---|---|---|---|---|
| K1 | Zigbee key, Thread dataset and Meshtastic channel keys to the offline kit and OpenBao KV, never Git | Migration M1 step 4, M4 step 1 | `.gitignore`; review | Procedure |
| K2 | Pro token only in the password manager; never in the shell or Git | Runbook 5 | Runbook 5 | Procedure |
| K3 | `.gitignore` blocks `*.dataset`, `*backup*`, `*token*`, `*.key`, `*.pem` | `.gitignore` | Review | Met; also `*.env` except the sample, and build output |
| K4 | No secret on a `sudo` command line | Runbook 11, 15.2 | `tools/validate-offline.sh` | Met (added, D-I16) |

## 9. Observability (v1.1 §7)

| # | Requirement | Where | Check | Status |
|---|---|---|---|---|
| O-1 | Health collector every 30 s; never connects to a radio port | `health/` | `tests/unit/health-collector.bats` (every metric, against fixtures); integration test; shellcheck | Met |
| O-2 | Radio presence from `/dev/radio/*` and `lsusb` | `wyse_radio_present` | Collector run | Departure: the SDR is found in `/sys/bus/usb/devices`, not `lsusb` (D-I20) |
| O-3 | Consumer sessions counted from `ss` on the gateway | `wyse_consumer_connected` | Collector run | Met |
| O-4 | `wyse_readsb_messages_total` | `wyse_readsb_messages_last1min` (gauge) | Collector run | Departure: different name and meaning (D-I20) |
| O-5 | `wyse_otbr_role`, `wyse_otbr_neighbours` | `wyse_otbr_state{state}`, `wyse_otbr_neighbours` | Collector run | Departure: role metric renamed, role as a label (D-I20) |
| O-6 | Alert rules on `mon-01` through the alert gateway on `ups-01` | `health/README.md` (proposed expressions) | — | **Deferred** (phase 8) |
| O-7 | Firewall drop alert (v1.1 §7) has a metric to use | `wyse_firewall_dropped_packets_total`, `wyse_firewall_loaded` | Unit test on a captured ruleset; integration test through node exporter | Met (added, D-I25) |

## 10. Deliverables and working rules (Arch: deliverables)

| # | Requirement | Where | Status |
|---|---|---|---|
| D1 | Repository layout: README, ARCHITECTURE, runbook, migration, decisions, `config/`, `otbr/`, `health/`, `.gitignore` | Repository root | Met; adds `CHANGELOG.md`, `docs/validation.md`, `docs/design-v1.1.md`, `docs/components.md`, `docs/configuration.md`, this file, `tools/` |
| D2 | A placeholder left in place fails validation | `tools/validate-offline.sh`, runbook `noph` | Met; `fill` also refuses an empty value (D-I23). Both helpers are unit-tested from the runbook's own text |
| D3 | Rule 1: explicit commands; no scripts that change the device (the collector is a runtime component) | Runbook | Met, with one recorded departure: the optional seed ISO's two late commands (EFI fallback check, copy of the repository to `/opt`; D-I26). `validate-offline.sh` and `tests/` run on a workstation or in CI; `build-in-container.sh` runs only in a container |
| D4 | Rule 2: never connect to or change a live device | Whole repository | Met. Tests and CI use containers only and hold no site address or secret (D-I28) |
| D5 | Rule 3: validate offline whatever can be; list what cannot | `docs/validation.md`; `tests/` (`tests/README.md`) | Met; repeated on every push by `.github/workflows/ci.yml` |
| D6 | Rule 4: check every package, option and path against 26.04; mark what is unverified | `docs/validation.md`, `docs/components.md` | Met |
| D7 | Rule 5: pin versions and commits, record checksums | `otbr/PINNED`, `otbr/SHA256SUMS`, `iso/PINNED`, `tools/ci/tools.lock`; GitHub Actions pinned by commit ID | Met. The OTBR package also has an SBOM (D-I29); the known flaws in its bundled libraries are each answered in `tools/sbom/grype.yaml` (D-I30) |
| D8 | Rule 6: never commit secrets | `.gitignore`; validator secret check; gitleaks over the whole history in CI; `iso/check-user-data.py` for the seed | Met |
| D9 | Rule 7: British English, short plain sentences | All documents | Met |

## 11. Acceptance tests

| Test | Specification | Runbook | When | Proves |
|---|---|---|---|---|
| T1 Hardware | v1.1 §11 | 17; 16 | After M4 | P2, H4, H6 |
| T2 Listeners | v1.1 §11 | 17 | End of 12 (partly); after M4 | S1 |
| T3 Firewall | v1.1 §11 | 17 | End of 12 | S1, F-5 |
| T4 Zigbee | v1.1 §11 | 17; M1 | M1 | S3 |
| T5 Thread | v1.1 §11 | 17; M2 | M2; again after 15.3 | S7, N4 |
| T6 Forward filter | v1.1 §11 | 17; M2 | M2 | F-5 |
| T7 Meshtastic | v1.1 §11 | 17; M4 | M4 | S4 |
| T8 ADS-B | v1.1 §11 | 17; M3 | M3 | S8 |
| T9 Observability | v1.1 §11 | 17 | End of 12 (time); phase 8 (alert) | T-1, O-6 |
| T10 Cold boot | v1.1 §11 | 17 | After M4 | P2, F-1 |
| T11 Hardening | Arch: tests | 17 (checklist) | End of 12 | H1–H10 |
| T12 Pro and Livepatch | Arch: tests | 17; 5 | End of 12 | P10, P11, P13 |
| T13 Footprint | Arch: tests | 17 | End of 12 | P7, T-3 |
| T14 Power | Arch: tests | 17; 11 | End of 12 (first half); with `ups-01` test 2 | N5 |

## 12. Open items (Arch O1–O8)

| # | Item | Status |
|---|---|---|
| O1 | EFI fallback path on the 3040 | Checked in the packages; confirm on the device (runbook 2) |
| O2 | OTBR package in 26.04 | Resolved: not packaged; pinned, reproducible off-device build |
| O3 | readsb 3.16 options and defaults file | Resolved |
| O4 | Time daemon and its default sources | Resolved: chrony; all three default source directives removed |
| O5 | Livepatch MOK import with Secure Boot | Expected not needed; confirm in T12 |
| O6 | zram package | Resolved: `systemd-zram-generator` |
| O7 | W8 | Decided by the owner, 12 December 2026 |
| O8 | ESP32-C6 RCP on USB; Omada RA guard and MLD snooping | Open: device (M2, T5) |
