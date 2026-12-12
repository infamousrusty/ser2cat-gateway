# Configuration reference

Repository v2.1.1 · 12 December 2026

Every file this repository installs on the Wyse: where it goes, how it is
installed, which placeholders it holds, which runbook step installs it, and
which part of the specification it implements. What each file changes from
Ubuntu's defaults is in `docs/components.md`.

`tools/validate-offline.sh` fails if a file under `config/` or `health/` is
missing from the file table below.

## Conventions

- **The path is the target.** `config/etc/ser2net.yaml` is installed as
  `/etc/ser2net.yaml`. `health/` files are the exception: their targets are in
  the table.
- **The first comment line names the target** and the host
  (`wyse-usb-gw-01`), so a copy found on the device can be traced back here.
- **Placeholders** are upper-case words such as `GW_IP`, filled in on the
  device by the runbook's `fill` helper. Comment lines are never filled. A
  placeholder left in a non-comment line fails the runbook's `noph` check, and
  in `nftables.conf` it also fails `nft -c`.
- **nftables variables are lower case** (`$haos_ip`), so filling a placeholder
  never rewrites a variable name (D-I10).
- **No secrets.** The only secret placeholder, `NUT_PASSWORD`, is pasted in on
  the device in an editor. Nothing secret is ever committed (README, "Secrets").
- **Installed with `install`, never copied over.** The runbook sets mode and
  owner explicitly, so a wrong umask cannot leave a file world-writable.

## Files

| Repository file | Installed as | Mode, owner | Placeholders | Runbook | Replaces or adds | Specification |
|---|---|---|---|---|---|---|
| `config/etc/apt/apt.conf.d/52wyse-gateway` | same | 0644 root | none | 4.5 | adds; read after `50unattended-upgrades` | arch §3.3; D-I12 |
| `config/etc/default/motd-news` | same | 0644 root | none | 4.4, only if `motd-news-config` is installed | replaces | arch §3.2 |
| `config/etc/systemd/zram-generator.conf` | same | 0644 root | none | 4.6 | adds; overrides `/usr/lib/systemd/zram-generator.conf` | arch §3.2; O6 |
| `config/etc/netplan/60-wyse.yaml` | same | **0600** root | `LAN_IF` | 6.1 (console) | adds; the installer's file moves to `/root/netplan-installer/` | v1.1 §2, §4; D-I3 |
| `config/etc/sysctl.d/60-wyse-gateway.conf` | same | 0644 root | none | 6.2 | adds | arch §4; v1.1 §4; D-I3 |
| `config/etc/modprobe.d/wyse-gateway.conf` | same | 0644 root | none | 6.3, then `update-initramfs -u` | adds | arch §4; D-I7 |
| `config/etc/chrony/chrony.conf` | same | 0644 root | `UPS01_IP` | 7 | replaces; Ubuntu's kept as `chrony.conf.ubuntu` | arch §3.5; v1.1 §7; O4 |
| `config/etc/ssh/sshd_config.d/10-wyse-gateway.conf` | same | 0644 root | `GW_IP`, `ADMIN_USER` | 8 | adds; other drop-ins move to `/root/sshd-installer/` | arch §4; v1.1 §8; D-I17 |
| `config/etc/nftables.conf` | same | 0755 root | `LAN_IF`, `MGMT_NET`, `UPS01_IP`, `HAOS_IP`, `HAOS_MAC`, `MESH_CLIENT_IP`, `APPS01_IP`, `MON01_IP` | 9, with the 5-minute rollback timer | replaces; Ubuntu's kept as `nftables.conf.ubuntu` | arch §4; v1.1 §6.1; D-I10, D-I15, D-I21 |
| `config/etc/systemd/system/nftables.service.d/10-wyse-gw.conf` | same | 0644 root | none | 9 | adds | arch §4 |
| `config/etc/systemd/journald.conf.d/90-wyse.conf` | same | 0644 root | none | 10 | adds | arch §3.5; v1.1 §7 |
| `config/etc/nut/nut.conf` | same | **0640 root:nut** | none | 11 | replaces; Ubuntu's `/etc/nut` kept in `/root/nut-packaged` | arch §2 (W8) |
| `config/etc/nut/upsmon.conf` | same | **0640 root:nut** | `UPS01_IP`, `NUT_PASSWORD` (secret: pasted in an editor) | 11 | replaces | arch §2 (W8); D-I16 |
| `config/etc/systemd/system/nut-monitor.service.d/20-hardening.conf` | same | 0644 root | none | 11 | adds | arch §3.3 (minimal privileges); D-I22 |
| `config/etc/default/prometheus-node-exporter` | same | 0644 root | `GW_IP` | 12 | replaces | v1.1 §7 |
| `config/etc/systemd/system/prometheus-node-exporter.service.d/10-wyse.conf` | same | 0644 root | none | 12 | adds | v1.1 §7 |
| `config/etc/systemd/system/prometheus-node-exporter.service.d/20-hardening.conf` | same | 0644 root | none | 12 | adds | arch §3.3 (minimal privileges); D-I24 |
| `health/wyse-health-collector` | `/usr/local/sbin/wyse-health-collector` | 0755 root | none | 12 | adds | v1.1 §7; arch §3.3; D-I8 |
| `health/wyse-health.service` | `/etc/systemd/system/wyse-health.service` | 0644 root | none | 12 | adds | v1.1 §7; D-I8 |
| `health/wyse-health.timer` | `/etc/systemd/system/wyse-health.timer` | 0644 root | none | 12 | adds; enabled | v1.1 §7 |
| `config/etc/udev/rules.d/90-wyse-radios.rules` | same | 0644 root | `ZIGBEE_VID`, `ZIGBEE_PID`, `ZIGBEE_SERIAL`, `THREAD_VID`, `THREAD_PID`, `THREAD_SERIAL`, `MESH_VID`, `MESH_PID`, `MESH_SERIAL` | 13.2, once per radio, during M1–M4 | adds | v1.1 §1 |
| `config/etc/ser2net.yaml` | same | 0644 root | `GW_IP`, `HAOS_IP`, `MESH_CLIENT_IP`, `ZIGBEE_LINE` | 14.1 | replaces; Ubuntu's kept as `ser2net.yaml.ubuntu` | v1.1 §1; arch §3.1; D-I4 |
| `config/etc/systemd/system/ser2net.service.d/10-wyse.conf` | same | 0644 root | none | 14.1 | adds | v1.1 §8; D-I4 |
| `config/etc/default/otbr-agent` | same | 0644 root | `LAN_IF`, `GW_IP`, `RCP_BAUD` | 15.1 | adds (the package ships none) | v1.1 §4; D-I1 |
| `config/etc/systemd/system/otbr-agent.service.d/10-wyse.conf` | same | 0644 root | none | 15.1 | adds; clears upstream's `RestartPreventExitStatus` | v1.1 §4; D-I30 |
| `config/etc/systemd/system/otbr-agent.service.d/20-hardening.conf` | same | 0644 root | none | **15.3, only after T5 passes** | adds | v1.1 §4; D-I9, D-I14 |
| `config/etc/default/readsb` | same | 0644 root | `GW_IP`, `LAT`, `LON` | 15.4 | replaces; Ubuntu's kept as `readsb.ubuntu` | v1.1 §5; arch §3.1; D-I5 |
| `config/etc/systemd/system/readsb.service.d/10-wyse.conf` | same | 0644 root | none | 15.4 | adds | v1.1 §8 |
| `config/etc/systemd/system/rtl-tcp.service` | same | 0644 root | `GW_IP` | 15.4; never enabled | adds | v1.1 §1; arch §3.1 |
| `config/etc/usbguard/usbguard-daemon.conf` | same | **0600** root | none | 16, after M4 | replaces | arch §4; v1.1 §8; D-I6 |

**Made on the device, then copied back.** `/etc/usbguard/rules.conf`
(runbook 16) is generated from the radios actually present. Copy it into the
repository as `config/etc/usbguard/rules.conf` once it is final. It holds
device IDs and serials, no secrets.

**Installed from the build, not from `config/`.** The `otbr-agent` package
(`/usr/sbin/otbr-agent`, `/usr/sbin/ot-ctl`,
`/usr/lib/systemd/system/otbr-agent.service`), built by `otbr/` and checked
against `otbr/SHA256SUMS` (runbook 0.4 and 15.1).

**Read by the installer, not installed.** `iso/user-data` and `iso/meta-data`
go on the optional seed ISO (runbook 0.7 and 2; D-I26). The Ubuntu installer
reads its answers from them. They hold no placeholder and no secret;
`iso/check-user-data.py` enforces that. The seed's two late commands write
`/var/log/wyse-autoinstall.log` and a copy of this repository under
`/opt/wyse-radio-gateway` (root-owned; not used by any service).

## Placeholders

Values are recorded at runbook step 0.1 and kept in `~/wyse-values.env` on
the Wyse (mode 0600, no secrets). `tools/sample-values.env` holds sample
values, for offline validation only.

| Placeholder | Meaning | Format | Used in | Sample (validation only) |
|---|---|---|---|---|
| `GW_IP` | Wyse address on HA/IoT (DHCP reservation) | IPv4 | sshd, ser2net, rtl-tcp, node exporter, otbr-agent, readsb | `192.0.2.5` |
| `LAN_IF` | Wyse Ethernet interface (runbook 3.2) | interface name | netplan, nftables, otbr-agent | `enp1s0` |
| `HAOS_IP` | Home Assistant VM address | IPv4 | ser2net (`remaddr`), nftables | `192.0.2.10` |
| `HAOS_MAC` | Home Assistant VM NIC MAC | `aa:bb:cc:dd:ee:ff` | nftables (IPv6 forward path) | `bc:24:11:00:00:01` |
| `MESH_CLIENT_IP` | The one Meshtastic consumer (W2: HAOS) | IPv4 | ser2net (`remaddr`), nftables | `192.0.2.10` |
| `APPS01_IP` | `apps-01` (phase 12; until then its planned reservation, or the old ADS-B container under W3) | IPv4 | nftables | `198.51.100.20` |
| `MON01_IP` | `mon-01` (phase 8; until then its planned reservation) | IPv4 | nftables | `198.51.100.40` |
| `MGMT_NET` | Management network | IPv4 CIDR | nftables | `203.0.113.0/24` |
| `UPS01_IP` | `ups-01` | IPv4 | chrony, nftables, upsmon | `203.0.113.105` |
| `LAT`, `LON` | Receiver position | two decimal places | readsb | `51.50`, `-0.12` |
| `ADMIN_USER` | Admin account made by the installer | user name | sshd (`AllowUsers`) | `gwadmin` |
| `ZIGBEE_LINE` | Coordinator line settings, from ZHA | ser2net line spec, e.g. `115200n81` (`,rtscts` if ZHA uses flow control) | ser2net | `115200n81` |
| `RCP_BAUD` | Thread RCP baud, from the OTBR add-on | integer | otbr-agent | `460800` |
| `ZIGBEE_VID`, `ZIGBEE_PID`, `ZIGBEE_SERIAL` | Zigbee stick USB IDs and serial (runbook 13.1) | lower-case hex; serial string | udev rules | `10c4`, `ea60`, `sample0001` |
| `THREAD_VID`, `THREAD_PID`, `THREAD_SERIAL` | Thread RCP USB IDs and serial | as above | udev rules | `303a`, `1001`, `sample0002` |
| `MESH_VID`, `MESH_PID`, `MESH_SERIAL` | Meshtastic node USB IDs and serial | as above | udev rules | `1a86`, `55d4`, `sample0003` |
| `NUT_PASSWORD` | Password of NUT user `wyse` on `ups-01` | 32 letters and digits | upsmon. **Secret**: password manager only | `sample-not-a-secret` |

To add a placeholder: use it in the file in upper case, add it to
`tools/placeholders.txt`, add a sample value to `tools/sample-values.env`, add
a row here, and name it in the runbook's `fill` line for that file.

## Changing a file

1. Edit the file in this repository.
2. Run `tools/validate-offline.sh`, or `tests/run.sh` for every test
   (`tests/README.md`).
3. Record any change of design in `docs/decisions.md` and the change in
   `CHANGELOG.md`.
4. Commit, then repeat the file's runbook step on the Wyse: install, `fill`,
   `noph`, the step's check, then restart the service.
