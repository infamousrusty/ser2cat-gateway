# Wyse radio gateway: architecture v2.0

> **Public copy.** Addresses are documentation examples (RFC 5737), the
> Proxmox host and its guests are named by role, and the site's other
> documents are cited but not published. Nothing else in the agreed text is
> changed: decision D-I31 in `docs/decisions.md`.

| | |
|---|---|
| Version | 2.0, 12 December 2026 |
| Device | Dell Wyse 3040, `wyse-usb-gw-01` |
| OS | Ubuntu Server 26.04 LTS with Ubuntu Pro (Livepatch, ESM) |
| Status | Direction agreed by the owner. Nothing built yet |
| Supersedes | Design v1.1 (`docs/design-v1.1.md`) for the OS, packaging, hardening method, reboot policy and deliverable format. Everything else in v1.1 still stands and is referenced here by section number |
| Implementer | Claude Code, producing a Git repository. The owner runs every command on the device |

## Summary and what changed from v1.1

The Wyse holds four USB radios and serves each one to a single named consumer on the HA/IoT VLAN. No radio then depends on the Proxmox host or on USB passthrough, and Zigbee and Thread keep running through outages of that host, its rebuild included. The owner chose Ubuntu Pro for Livepatch: radio uptime matters more than a minimal install.

| Area | v1.1 | v2.0 | Why |
|---|---|---|---|
| OS | Ubuntu Server 24.04 + Pro | Ubuntu Server 26.04 LTS + Pro, standard amd64 installer, minimized server | `readsb` is in the 26.04 archive; standard support to May 2031 and Pro to May 2036; no release upgrade on the eMMC in 2029 |
| `readsb` | CI-built .deb | Ubuntu archive (universe, covered by esm-apps) | Packaged in 26.04 (3.16) |
| OTBR | CI-built .deb | Still built off the device from a pinned commit, unless 26.04 now packages it | No change in principle (section 3.4) |
| CIS | `usg fix` with a tailoring file | Explicit hardening (section 4) now; `usg audit` once a 26.04 CIS profile is published | No USG CIS profile for 26.04 found as of December 2026 |
| Kernel | Not specified | GA kernel (`linux-generic`) only, never HWE | Longest Livepatch window |
| Reboots | Automatic | No automatic reboot. Livepatch covers high and critical kernel flaws; planned monthly reboot | Owner priority: radio uptime |
| Firewall | `flush ruleset` | Own table `inet gw`, deleted and recreated; never flush the whole ruleset | Same pattern as `ups-01`; safe if another tool adds rules |
| Deliverable | Setup scripts (pack v1.0) | Config files plus a runbook of explicit commands; no scripts that change the device | Owner's working rule |
| Swap | Installer default | No swap on the eMMC; zram only | eMMC wear and space |
| Power | Not covered | On the UPS as a NUT secondary of `ups-01` (decision W8) | Clean shutdown in a long outage |

## Hardware, power and network

**Hardware**

- Intel Atom x5-Z8350 (four cores, x86-64-v2, no AVX2), 2 GB soldered RAM, 8 GB or 16 GB soldered eMMC. Units sold with ThinOS have 8 GB. Design for 8 GB.
- Use the standard amd64 installer. Never install the amd64v3 variant: it needs AVX2.
- BIOS before installing: update to Dell's latest 3040 release; set an admin password; Secure Boot on; after the install, boot from eMMC only (USB and PXE off); power on after AC loss.
- Some 3040s boot only the EFI fallback path. If the installed system will not boot, copy the signed shim and GRUB to `\EFI\BOOT\` (open item O1).
- USB port layout, extension cables and power budget: v1.1 section 2, unchanged.

**Power (W8, recommended)**

Plug the Wyse into the UPS and run `upsmon` as a NUT secondary of `ups-01` (203.0.113.105). In a long outage the Wyse then shuts down cleanly before the UPS cuts power, which protects the eMMC. It needs one more ACL (F11) and a third user in `ups-01`'s `upsd.users`. If the Wyse is not near the UPS, skip W8 and accept an unclean power loss.

**Network**

Unchanged from v1.1 sections 2 and 6.2: one untagged access port in HA/IoT, a DHCP reservation, consumers use the IP and never the name, SSH routed in from MGMT through an ACL, IPv6 on in the VLAN. Flow changes:

| # | From | To | Port | Purpose |
|---|---|---|---|---|
| F7 | Wyse | `ups-01` (203.0.113.105) | UDP 123 | Time (unchanged) |
| F10 | Wyse | Internet | TCP 443, 80 | Ubuntu archive, `esm.ubuntu.com`, `contracts.canonical.com`, `livepatch.canonical.com`, the snap store (Livepatch client refreshes) |
| F11 | Wyse | `ups-01` (203.0.113.105) | TCP 3493 | NUT secondary (W8) |

DNS (F8) stays on AdGuard. While the Proxmox host is down the Wyse cannot update, but every radio keeps serving: nothing on the serving path uses DNS.

## Services and OS build

**3.1 Services**

The service design is v1.1 section 1. Package sources for 26.04:

| Radio | Service | Listener (gateway IP only) | Consumer | Package |
|---|---|---|---|---|
| Zigbee coordinator | ser2net, raw TCP | 6638 | `haos` (ZHA) | `ser2net` (universe) |
| Thread RCP (ESP32-C6) | `otbr-agent`, REST | 8081, plus the IPv6 route into the mesh | `haos` | Built (3.4) |
| Meshtastic node | ser2net, raw TCP | 4403 | One named consumer (W2) | `ser2net` |
| Nooelec RTL-SDR | `readsb` | Beast 30005, JSON 30047 | `apps-01` (phase 12) | `readsb` (universe) |
| None | `rtl_tcp` | Disabled, `Conflicts=readsb.service` | Ad hoc only | `rtl-sdr` |
| Metrics | `prometheus-node-exporter` | 9100 | `mon-01` (phase 8) | Archive |

Each service accepts one connection from one address, enforced by nftables on the Wyse and by the consumer's Proxmox firewall. ser2net uses `kickolduser` and a limit of one connection.

**3.2 Install**

- Ubuntu Server 26.04 LTS, standard amd64 ISO, "Ubuntu Server (minimized)".
- Whole eMMC, ext4, no LVM, no swap partition. Hostname `wyse-usb-gw-01`. OpenSSH server with the admin's imported public key. No featured snaps.
- After the first boot, purge what a radio gateway does not use: `cloud-init`, `multipath-tools`, `open-iscsi`, and `lxd-installer` or `modemmanager` if present.
- Turn off advertising: `ENABLED=0` in `/etc/default/motd-news`, and `pro config set apt_news=false`.
- Remove `/swap.img` if the installer created it. Add zram at 50% of RAM (`systemd-zram-generator`, or the 26.04 equivalent; open item O6).
- Mount `/` with `noatime`. `/tmp` on tmpfs.

**3.3 Ubuntu Pro and Livepatch**

- Attach with `sudo pro attach` and no token argument, so the Pro client prints a code to enter at ubuntu.com. The token never touches the shell history or Git.
- Enable `esm-infra`, `esm-apps` and `livepatch`.
- Keep `snapd`: the Livepatch client is a snap. Set `snap set system refresh.retain=2` and a refresh window such as `snap set system refresh.timer=mon,04:00-05:00`.
- Stay on the GA kernel (`linux-generic`). Do not install the HWE kernel.
- Secure Boot: if `canonical-livepatch status --verbose` reports a module signing problem, import Canonical's Livepatch key with `mokutil` as Ubuntu's Livepatch FAQ describes (O5).
- `unattended-upgrades`: keep Ubuntu's stock origins, which include the ESM apps and infra security pockets. Set `Unattended-Upgrade::Automatic-Reboot "false"`.
- Reboot policy: one planned reboot a month, announced to HA, or sooner if Livepatch reports that the running kernel's coverage is ending. Livepatch patches each kernel for 9 to 13 months only, so planned reboots never stop entirely. The health collector exports `reboot_required` and the Livepatch state.

**3.4 OTBR build**

- First check whether 26.04 packages it: `apt-cache policy otbr-agent ot-br-posix`. If it does, use the archive package.
- Otherwise build from a pinned `ot-br-posix` commit in a disposable Ubuntu 26.04 amd64 container or VM, never on the Wyse. Options from v1.1 section 3: `INFRA_IF_NAME=<if> WEB_GUI=0 REST_API=1 FIREWALL=0 NAT64=0 DNS64=0 BACKBONE_ROUTER=0 BORDER_ROUTING=1`. Confirm the option names against the pinned commit.
- Package a .deb from a staged install: binaries, the systemd unit, `/etc/default/otbr-agent` and the sysctl drop-in. Record the commit, build flags and the .deb's SHA-256 in the repository.
- `runner-01` does not exist until phase 6, so the build instructions must work on any Linux host with a container runtime now, and move to Forgejo CI later.
- Agent options and hardening drop-in: v1.1 section 4.

**3.5 Time, storage and logs**

- chrony as a client of `ups-01` only: `server 203.0.113.105 iburst`, `port 0`, `cmdport 0`. Remove every default source Ubuntu 26.04 ships, including any in `/etc/chrony/sources.d/` (O4). `sudo chronyc` still works over its local socket.
- journald persistent, `SystemMaxUse=200M`.
- `readsb` writes JSON to `/run/readsb` (tmpfs); no state file.
- Logs stay local until phase 8, then go to `mon-01` over TLS (v1.1 section 7).

## Hardening, firewall and secrets

**Hardening (explicit, until a USG CIS profile for 26.04 exists)**

- SSH: keys only, `ListenAddress` set to the gateway IP, `AllowUsers` the admin user, no root login, no forwarding. nftables admits MGMT only. From phase 3, the OpenBao SSH CA (`TrustedUserCAKeys`).
- `sudo` asks for a password (Ubuntu's default; keep it).
- USBGuard: `ImplicitPolicyTarget=block`, policy generated after discovery from each radio's ID, serial and port, plus the internal hubs. Keyboards blocked. Recovery: SSH from MGMT, or the BIOS password and a USB boot.
- sysctl: IPv4 forwarding off; IPv6 forwarding on for OTBR, with `accept_ra=2` on the infrastructure interface; `kernel.kptr_restrict=2`, `kernel.dmesg_restrict=1`, `kernel.unprivileged_bpf_disabled=1`, `fs.suid_dumpable=0`; ICMP redirects and source routing off; `log_martians=1`.
- Kernel modules: the DVB drivers that would claim the RTL-SDR blacklisted (check whether the `rtl-sdr` package already ships the blacklist); Wi-Fi and Bluetooth off in the BIOS or blacklisted if the unit has them.
- systemd sandboxing drop-ins for ser2net and `readsb` (v1.1 section 8) and `otbr-agent` (v1.1 section 4). AppArmor stays enforcing.
- Running services are only those in 3.1 plus `sshd`, `chronyd`, `nftables`, `usbguard`, `unattended-upgrades`, `snapd`, the Livepatch client and, with W8, `nut-monitor`.
- When a 26.04 CIS profile ships: `usg audit cis_level1_server` with a tailoring file that exempts IPv6 forwarding and RA acceptance on the infrastructure interface only.

**Firewall**

- Rules: v1.1 section 6.1, in a table named `inet gw`.
- Load with the same pattern as `ups-01`: `table inet gw`, `delete table inet gw`, then the definition. Never `flush ruleset`.
- Drop-in for `nftables.service` so stopping it deletes only `inet gw`.
- Apply with a 5-minute rollback timer (`systemd-run --on-active=5min ... nft delete table inet gw`), as in the `ups-01` runbook, step 11.
- Output policy stays accept (v1.1). W8 needs nothing inbound: `upsmon` connects out.

**Secrets**

v1.1 section 9, unchanged: the Zigbee network key, the Thread dataset and the Meshtastic channel keys go to the offline kit and OpenBao KV, never Git. The Ubuntu Pro token lives only in the password manager.

## Deliverables and working rules for Claude Code

**Repository `wyse-radio-gateway` (v2.0)**

```
README.md          What the gateway is and how to use this repository
ARCHITECTURE.md    This document
docs/runbook.md    Bare Wyse to passing T1-T14: explicit commands, a check after each step
docs/migration.md  M1-M4 from v1.1 section 10, updated for this design
docs/decisions.md  W1-W8 and the OS decision, with dates
config/            Every file exactly as installed; the folder path is the target path
                   (config/etc/ser2net.yaml, config/etc/nftables.conf, ...)
otbr/              Build instructions, packaging files, pinned commit, checksums
health/            Collector script, its systemd service and timer
.gitignore         Blocks *.dataset, *backup*, *token*, *.key, *.pem
```

Placeholders in config files: `GW_IP`, `LAN_IF`, `HAOS_IP`, `HAOS_MAC`, `MESH_CLIENT_IP`, `APPS01_IP`, `MON01_IP`, `MGMT_NET` (203.0.113.0/24), `UPS01_IP` (203.0.113.105), `LAT`, `LON` (two decimal places). A placeholder left in place must make that file's validation fail.

**Working rules**

1. Explicit commands only. The runbook copies each file and runs each command where the owner can read it, with a check after each step. No setup or install scripts that change the device. The health collector is a runtime component and is allowed.
2. Never connect to or change a live device. The owner runs the runbook.
3. Validate offline whatever can be: `nft -c -f` with sample values, `systemd-analyze verify` for units, `shellcheck` for scripts, a YAML lint of `ser2net.yaml`. List what could not be validated.
4. Check every package name, option and path against Ubuntu 26.04 (packages.ubuntu.com for resolute, and the installed man pages) before relying on it. Mark anything unverified as such.
5. Pin versions and commits, and record checksums.
6. Never commit secrets.
7. British English, short plain sentences.

## Acceptance tests and open items

**Tests**

v1.1 T1 to T10 are unchanged. T11 becomes: the section 4 hardening checklist passes, and `usg audit` passes once a 26.04 profile exists. New tests:

| # | Test | Pass |
|---|---|---|
| T12 | Pro and Livepatch | `pro status` shows esm-infra, esm-apps and livepatch enabled. `canonical-livepatch status --verbose` shows the running kernel supported and its patches applied, or none due |
| T13 | Footprint | `/` under 60% full with everything installed; `swapon --show` lists zram only; `journalctl --disk-usage` under 200 MB |
| T14 | Power (W8) | `upsc ups@203.0.113.105 ups.status` returns `OL`; the Wyse shuts down cleanly during `ups-01` test 2 and comes back when power returns |

**Open items**

| # | Item |
|---|---|
| O1 | The 3040's EFI boot path: whether Ubuntu's installer writes the fallback `\EFI\BOOT\BOOTX64.EFI` |
| O2 | An OTBR package in 26.04; if none, the off-device .deb build is untested |
| O3 | `readsb` 3.16: the `--net-json-port` option and the format of the packaged `/etc/default/readsb` |
| O4 | Which time daemon 26.04 installs by default, and how to remove its default sources |
| O5 | Livepatch with Secure Boot on the 3040: whether a MOK import is needed |
| O6 | The zram package name on 26.04 |
| O7 | W8: the Wyse on the UPS, and the third NUT user on `ups-01` |
| O8 | Carried from v1.1 section 13: ESP32-C6 RCP stability on the Wyse's USB; Omada RA guard and MLD snooping with OTBR |

## Sources

- Site documents, not published: the base design (kept here as `docs/design-v1.1.md`), and the build notes and runbook of `ups-01` (time source, NUT, nftables pattern)
- [Ubuntu ESM and Pro support dates](https://ubuntu.com/esm) (26.04: May 2031, Pro May 2036)
- [What is included in Ubuntu Pro](https://ubuntu.com/pro/docs/services-overview/) (esm-apps covers universe; Livepatch)
- [Kernels covered by Livepatch](https://ubuntu.com/security/livepatch/docs/client/reference/platform/supported-kernels/) (9 to 13 months per kernel) and the [Livepatch FAQ](https://discourse.ubuntu.com/t/livepatch-faq/24760) (high and critical CVEs, snapd, MOK import)
- [readsb in Ubuntu 26.04](https://packages.ubuntu.com/resolute/readsb)
- [Ubuntu 26.04 keeps the amd64 (v1) baseline by default](https://www.omgubuntu.co.uk/2026/09/ubuntu-amd64v3-iso-downloads)
- [USG CIS profiles for 24.04, released March 2025](https://www.ubuntu.com/blog/hardening-automation-for-cis-benchmarks-now-available-for-ubuntu-24-04-lts)
- [Wyse 3040 specifications](https://inquirecontent1.ingrammicro.com/Manufacturer-Brochure/1068071420.pdf) (RAM, eMMC by OS)
- [Wyse 3040 fails to boot without the EFI removable path](https://community.allstarlink.org/t/dell-wyse-3040-computer-cannot-boot-into-debian/21015)

---

## Implementation status (repository v2.1.1, 12 December 2026)

Everything above this line is architecture v2.0 as agreed. The public copy
changes only what the note at the top lists (D-I31). This
section records what building the repository found. Detail and evidence:
`docs/validation.md`; decisions: `docs/decisions.md`.

**Open items**

| # | Status | Finding on Ubuntu 26.04 |
|---|---|---|
| O1 | Checked in packages; confirm on the device | `grub-install` writes the signed shim to `\EFI\BOOT\BOOTX64.EFI` by default and the GRUB and shim package scripts refresh it. The runbook checks it in the installer shell before the first reboot (step 2), the optional seed ISO runs the same check, and the health collector watches it |
| O2 | Resolved | No OTBR package in 26.04. Built from `v2026.12.0` off the device. v2.0.1 pins the image digest and an archive snapshot; two independent builds gave the same SHA-256 (`otbr/SHA256SUMS`). v2.1.0 ran the documented container path as well (same SHA-256) and repeats it in CI |
| O3 | Resolved | `--net-json-port` exists in 3.16. The packaged defaults file uses four option variables and opens input ports on every address; the repository's file replaces it |
| O4 | Resolved | chrony. Its defaults are NTS pools in `sources.d`, DHCP servers in `/run/chrony-dhcp` and `conf.d/ubuntu-nts.conf`; the repository's `chrony.conf` drops all three |
| O5 | Expected not needed; confirm in T12 | Livepatch FAQ: kernels from April 2021 carry the Livepatch key |
| O6 | Resolved | `systemd-zram-generator` (universe) |
| O7 | **Decided (W8)** | The owner confirmed on 12 December 2026 that the Wyse sits behind the UPS. Runbook steps 0.3 and 11; test T14 |
| O8 | Open (device) | Migration M2 and test T5 |

**Departures from the text above**

- §3.4: the OTBR package ships only the binaries and the unit. Site files come
  from `config/` (D-I1). The setup option `DNS64` no longer exists; the
  equivalent CMake options are recorded in `otbr/README.md` (D-I2).
- §4 sysctl: RA on the infrastructure interface is accepted by
  systemd-networkd (`accept-ra: true` in netplan), not by `accept_ra=2` (D-I3).
- Deliverables: the repository adds `docs/validation.md`, `docs/design-v1.1.md` (the
  base design this document cites by section), `tools/` (offline validator,
  sample values, placeholder list), `CHANGELOG.md`, and three references:
  `docs/components.md` (each component against Ubuntu's defaults),
  `docs/configuration.md` (each file) and `docs/traceability.md` (each
  requirement, where it is met and its status).
- Extra placeholders, all checked by the validator: `ADMIN_USER`,
  `ZIGBEE_LINE`, `RCP_BAUD`, the radios' USB IDs and serials, and
  `NUT_PASSWORD` (pasted in on the device, never committed).

**Changes in v2.0.1** (review of v2.0.0; `CHANGELOG.md`, D-I14 to D-I19)

- §4 secrets: no secret goes on a `sudo` command line, because `sudo` logs
  command lines and the journal goes to `mon-01` from phase 8. The NUT password
  is pasted into an editor. The Thread dataset goes to the agent's REST API on
  standard input. The validator enforces this (D-I16).
- v1.1 §4 hardening drop-in: `/run` writable for the agent's control socket,
  which the pinned source places there; system subtrees under `/run` stay
  read-only (D-I14).
- §4 SSH: the drop-in sorts first (`10-`), and installer drop-ins are moved
  aside (D-I17).
- v1.1 §6.1: IPv6 echo is rate-limited like IPv4 (D-I15).
- §3.4 checksums: the OTBR build is pinned to an image digest and an archive
  snapshot, so the recorded SHA-256 can be reproduced independently, and a
  mismatch stops the installation (D-I18).

**Changes in v2.1.0** (second review, with the services running under systemd
in containers; `CHANGELOG.md`, D-I21 to D-I30)

- v1.1 §6.1 drop rules: the statements are reordered so that the log is
  rate-limited and the counter counts every packet. As written, every dropped
  packet was logged (D-I21).
- Hardening: `prometheus-node-exporter` and `nut-monitor` now run sandboxed.
  T14 is the acceptance test for the second (D-I22, D-I24).
- v1.1 §7: the firewall drop counters and the state of `table inet gw` are
  exported as metrics (D-I25).
- Working rule 1: an optional seed ISO answers the installer's questions and
  carries the repository. It holds no secret, and it configures nothing: the
  runbook still does that with explicit commands (D-I26).
- Working rule 3 and §3.4: the offline checks are now a test suite that runs
  the same way on a workstation and on GitHub Actions; the OTBR package has
  an SBOM. "Forgejo CI later" still stands for phase 6 (D-I27 to D-I29).
- v1.1 §4 hardening, `otbr-agent`: its drop-in clears upstream's
  `RestartPreventExitStatus=SIGKILL`, so the agent is started again after an
  out-of-memory kill. Four known flaws in its bundled HTTP library are
  accepted for a limited time, behind the firewall and the memory limit
  (D-I30).
- The runbook's `fill` helper refuses an empty value (D-I23).

**Changes in v2.1.1** (the public copy; `CHANGELOG.md`, D-I31 and D-I32)

- Nothing installed on the gateway changes.
- The repository is published under the MIT licence, as one commit in a new
  repository. Addresses, the names of unpublished documents and the Proxmox
  host's identifiers were replaced first (D-I31).
- §3.4: the `otbr-agent` package carries the licence texts of the parts built
  into it. Its two programs and its unit are the same bytes as before
  (D-I32).
