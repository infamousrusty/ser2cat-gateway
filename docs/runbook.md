# Runbook: bare Wyse 3040 to passing T1–T14

Repository `wyse-radio-gateway` v2.1.1 · 12 December 2026 · design: `ARCHITECTURE.md`
(v2.0) on top of `docs/design-v1.1.md`.

Every change is a command you can read before you run it. Each step ends with
a **Check**. Do not start the next step while a check fails.

| Where | Meaning |
|---|---|
| **Console** | Keyboard and screen on the Wyse |
| **Wyse** | SSH session to the Wyse as the admin user |
| **Workstation** | Your admin machine on MGMT, with this repository |
| **ups-01** | SSH session to the Raspberry Pi |
| **HA** | Home Assistant UI or its terminal |
| **Proxmox** | Shell on the Proxmox host |

The radios move to the Wyse in `docs/migration.md` (M1–M4). Sections 1–12
build and test the gateway **without radios**. Sections 13–15 install each
radio's service, and you run them **inside** the migration windows. Section 16
locks down USB once all four radios are in place.

---

## 0. Before you start

### 0.1 Record the values (Workstation)

Fill in this table on paper or in your password manager notes (nothing here is
secret). The NUT password is the only secret: it lives in the password manager
and is pasted in at step 11.

**Secrets never go on a `sudo` command line.** `sudo` (and `sudo-rs`, the 26.04
default) writes each command line it runs to the journal, and from phase 8 the
journal is forwarded to `mon-01`. The NUT password is pasted into an editor
(step 11). The Thread dataset goes to the agent on standard input, without
`sudo` (step 15.2). `tools/validate-offline.sh` checks this runbook for
secrets on `sudo` lines.

| Name | Meaning | Value |
|---|---|---|
| `GW_IP` | Wyse address on HA/IoT (DHCP reservation) | |
| `LAN_IF` | Wyse Ethernet interface name (step 3.2 tells you) | |
| `HAOS_IP` | Home Assistant VM address | |
| `HAOS_MAC` | Home Assistant VM NIC MAC (Proxmox, VM hardware) | |
| `MESH_CLIENT_IP` | The one Meshtastic consumer (W2: HAOS) | |
| `APPS01_IP` | `apps-01` address (phase 12; until then its planned reservation, see step 9) | |
| `MON01_IP` | `mon-01` address (phase 8; same note) | |
| `MGMT_NET` | Management network | `203.0.113.0/24` |
| `UPS01_IP` | `ups-01` | `203.0.113.105` |
| `LAT`, `LON` | Receiver position, two decimal places | |
| `ADMIN_USER` | Admin account created by the installer | |
| `ZIGBEE_LINE` | Zigbee line settings, from ZHA today, e.g. `115200n81` | |
| `RCP_BAUD` | Thread RCP baud, from the OTBR add-on today, e.g. `460800` | |

### 0.2 Network (Omada controller)

1. One switch port for the Wyse: access port, untagged HA/IoT VLAN, PoE off.
   If the switch runs RA guard, ND inspection or MLD snooping on IoT ports,
   exempt this port (test T5 shows whether it matters).
2. DHCP reservation for the Wyse's MAC (on the label, or step 3.2) at `GW_IP`.
3. ACLs, from design v1.1 §6.2 and architecture v2.0 "Network":

| # | From | To | Port | Now? |
|---|---|---|---|---|
| F1 | `HAOS_IP` | `GW_IP` | TCP 6638, 8081 | Yes |
| F2 | `haos` ↔ Thread mesh | via `GW_IP` | same VLAN, no ACL | Yes |
| F3 | `MESH_CLIENT_IP` | `GW_IP` | TCP 4403 | Yes |
| F4 | `APPS01_IP` | `GW_IP` | TCP 30005, 30047 | Phase 12 |
| F5 | `MON01_IP` | `GW_IP` | TCP 9100 | Phase 8 |
| F6 | `MGMT_NET` | `GW_IP` | TCP 22, ICMP | Yes |
| F7 | `GW_IP` | `UPS01_IP` | UDP 123 | Yes |
| F8 | `GW_IP` | AdGuard pair | UDP/TCP 53 | Yes |
| F9 | `GW_IP` | `MON01_IP` | TCP 6514 | Phase 8 |
| F10 | `GW_IP` | Internet | TCP 80, 443 | Yes |
| F11 | `GW_IP` | `UPS01_IP` | TCP 3493 | Yes |

**Check:** the port shows the VLAN; the reservation is listed.

### 0.3 ups-01: a NUT user and firewall rule for the Wyse (ups-01)

Add the third NUT user. Generate its password in your password manager:
letters and digits only, 32 characters (NUT's configuration parser treats
spaces, quotes and `#` specially).

```bash
sudo cp -a /etc/nut/upsd.users /etc/nut/upsd.users.bak-$(date +%F)
sudo nano /etc/nut/upsd.users
```

Add, with your password in place of the angle brackets:

```
[wyse]
    password = <NUT password for the Wyse>
    upsmon secondary
```

```bash
sudo upsd -c reload
```

Allow TCP 3493 from the Wyse in `ups-01`'s nftables, in the same way as the
Proxmox host's rule (`ups-01` build runbook), then reload with its rollback timer.

**Check:** `sudo journalctl -u nut-server -n 5` shows the reload with no error.
`sudo nft list ruleset | grep 3493` shows `GW_IP`.

### 0.4 Build the otbr-agent package (Workstation)

Follow `otbr/README.md`. Keep `otbr-agent_2026.12.0+wyse2_amd64.deb` and
`build-record.txt` with this repository.

**Check:** the SHA-256 in `build-record.txt` matches `otbr/SHA256SUMS`. If it
does not, stop: do not install the package. Compare the snapshot, toolchain
and commits in `build-record.txt` with the record in `SHA256SUMS`
(`otbr/README.md`, "What the checksum proves").

### 0.5 Validate the repository (Workstation)

```bash
cd wyse-radio-gateway
tools/validate-offline.sh
```

**Check:** `RESULT: all checks passed`.

### 0.6 Download and verify the installer (Workstation)

Use the standard **amd64** live-server ISO. Never the `amd64v3` one: the
Atom has no AVX2.

```bash
wget https://releases.ubuntu.com/26.04/SHA256SUMS https://releases.ubuntu.com/26.04/SHA256SUMS.gpg
gpg --keyid-format long --verify SHA256SUMS.gpg SHA256SUMS
wget https://releases.ubuntu.com/26.04/<live-server amd64 ISO named in SHA256SUMS>
sha256sum -c SHA256SUMS --ignore-missing
```

**Check:** `gpg` reports a good signature from the Ubuntu CD image key, and
`sha256sum` prints `OK` for the ISO. Write it to a USB stick.

### 0.7 Optional: the autoinstall seed (Workstation)

The seed is a small ISO for a **second** USB stick. It answers the
installer's questions in step 2 and carries this repository and the
`otbr-agent` package to the Wyse. It holds no password, key or token, and it
does not contain or replace the Ubuntu ISO. Without it, do step 2 by hand:
the installed system is the same. `iso/README.md` says what is on it and why.

```bash
OTBR_DEB=../otbr-out/otbr-agent_2026.12.0+wyse2_amd64.deb tests/run.sh iso
cat iso/out/wyse-radio-gateway-seed-*.iso.sha256
lsblk -o NAME,SIZE,MODEL,TRAN     # find the second stick, for example sdX
sudo dd if="$(ls iso/out/wyse-radio-gateway-seed-*.iso)" of=/dev/sdX bs=1M conv=fsync status=progress
```

`dd` overwrites the whole stick: check its name twice. `tests/run.sh iso`
needs Docker or Podman; it checks the answers file against its rules and the
installer's schema, then builds the ISO in the pinned tools image.

**Check:** the build prints `RESULT: all checks passed`. If you took the ISO
from a release instead, its SHA-256 is the one in that release's `SHA256SUMS`.
A build of the same tag with the same package gives the same SHA-256.

---

## 1. BIOS (Console)

Press F2 at power on.

1. Update the BIOS to Dell's latest release for the Wyse 3040, using the
   method on Dell's support page. Record the version before and after.
2. Set an admin password (never leave Dell's published default).
3. Boot: UEFI only. Secure Boot **on**. USB boot on, **for the install only**.
   PXE off.
4. Power management: power on after AC loss.
5. Wireless: Wi-Fi and Bluetooth off, if the unit has them.

**Check:** BIOS shows the new version, Secure Boot enabled, AC recovery "Power On".

## 2. Install Ubuntu Server 26.04 (Console)

Boot the USB stick.

| Screen | Choice |
|---|---|
| Type of install | Ubuntu Server (minimized) |
| Network | The DHCP address should be `GW_IP` |
| Storage | Use the entire eMMC; **untick** LVM; no encryption |
| Profile | Hostname `wyse-usb-gw-01`; user `ADMIN_USER` |
| Ubuntu Pro | Skip (attached in step 5) |
| SSH | Install OpenSSH server; import your public key; password login off |
| Featured snaps | None |

**Before you choose "Reboot Now" (O1):** open the installer shell (Help →
Enter shell) and run:

```bash
ls -l /target/boot/efi/EFI/BOOT/ /target/boot/efi/EFI/ubuntu/
cmp /target/boot/efi/EFI/BOOT/BOOTX64.EFI /target/boot/efi/EFI/ubuntu/shimx64.efi && echo FALLBACK-OK
```

Ubuntu 26.04's `grub-install` writes the signed shim to `\EFI\BOOT\BOOTX64.EFI`
unless told not to (checked in the package), so you should see `FALLBACK-OK`.
Only if it is missing, copy the signed files there:

```bash
mkdir -p /target/boot/efi/EFI/BOOT
cp /target/boot/efi/EFI/ubuntu/shimx64.efi /target/boot/efi/EFI/BOOT/BOOTX64.EFI
cp /target/boot/efi/EFI/ubuntu/grubx64.efi /target/boot/efi/EFI/ubuntu/mmx64.efi /target/boot/efi/EFI/BOOT/
```

Exit the shell, remove the USB stick, reboot.

**Check:** the Wyse boots from the eMMC to a login prompt. Then in the BIOS,
turn USB boot off.

### With the seed (step 0.7)

Plug in both sticks and boot the Ubuntu stick. The installer finds the seed by
its label (`CIDATA`) and shows only these screens:

| Screen | Do |
|---|---|
| Keyboard | Check the layout: you type the password with it |
| Network | The DHCP address should be `GW_IP` |
| Profile | Hostname `wyse-usb-gw-01`; user `ADMIN_USER`; a password |
| SSH | Import your public key. OpenSSH server and "password login off" are already set |
| Confirm destructive action | Continue |

The rest follows the table above without asking: minimised install, the whole
eMMC, no LVM, no swap file, no snaps, no Pro token. The seed lets the
installer choose only an eMMC disk. If it finds none, it stops with an error
and writes nothing: install by hand.

**If the installer asks about the install type, storage, Ubuntu Pro or snaps,
it has not read the seed.** Stop there (nothing is written before "Confirm
destructive action") and install by hand, or check the second stick.

The seed runs the O1 check above itself, and copies the repository to
`/opt/wyse-radio-gateway` after checking its checksums. Before you choose
"Reboot Now", open the installer shell and read what it did:

```bash
cat /target/var/log/wyse-autoinstall.log
```

`FALLBACK-OK` or `FALLBACK-COPIED` is a pass for O1. `FALLBACK-CHECK` means
the fallback file is there but is not the installed shim: compare the files
as above. `KIT-COPIED` means step 3.3 needs no `scp`. Exit the shell, remove
**both** sticks, reboot, and turn USB boot off in the BIOS.

## 3. First login (Workstation, then Wyse)

### 3.1 Log in

```bash
ssh ADMIN_USER@GW_IP
```

### 3.2 Facts

```bash
hostnamectl
ip -br link
uname -r
dpkg -l 'linux-generic*' 'linux-image-*' | awk '/^ii/{print $2, $3}'
mokutil --sb-state
df -h /
swapon --show
lsblk -o NAME,SIZE,TYPE,MOUNTPOINT
```

Record the Ethernet interface name as `LAN_IF`.

**Check:**

- `linux-generic` is installed and `linux-generic-hwe-26.04` is not (GA kernel only).
- `mokutil` says `SecureBoot enabled`.
- The disk is 8 GB or 16 GB eMMC.

### 3.3 Copy the repository (Workstation)

```bash
scp -r wyse-radio-gateway ../otbr-out/otbr-agent_2026.12.0+wyse2_amd64.deb ADMIN_USER@GW_IP:
```

If you installed with the seed and its log says `KIT-COPIED`, the files are
already on the Wyse. On the Wyse, instead of the `scp`:

```bash
cp -r /opt/wyse-radio-gateway ~/wyse-radio-gateway
mv ~/wyse-radio-gateway/otbr-agent_*.deb ~/ || echo "no package on the seed: copy it from the workstation"
(cd ~ && grep _amd64.deb wyse-radio-gateway/otbr/SHA256SUMS | sha256sum -c -)
```

**Check:** `~/wyse-radio-gateway/VERSION` holds the version you built, and
`sha256sum` prints `OK` for the package.

### 3.4 Session set-up (Wyse, again in every new session)

Create the values file once (no secrets):

```bash
cat > ~/wyse-values.env <<'EOF'
GW_IP=
LAN_IF=
HAOS_IP=
HAOS_MAC=
MESH_CLIENT_IP=
APPS01_IP=
MON01_IP=
MGMT_NET=203.0.113.0/24
UPS01_IP=203.0.113.105
LAT=
LON=
ADMIN_USER=
ZIGBEE_LINE=
RCP_BAUD=
EOF
chmod 600 ~/wyse-values.env
nano ~/wyse-values.env
```

Then, in every session, load the values and two small helpers. `fill`
replaces the named placeholders in a file (comment lines left as they are).
It changes nothing if one of the named values is empty, so a forgotten value
cannot become an empty address in a file (D-I23). `noph` reports any
placeholder still in a file.

```bash
cd ~/wyse-radio-gateway
set -a; . ~/wyse-values.env; set +a
PH="$(paste -sd'|' tools/placeholders.txt)"
fill() { local f="$1"; shift; local a=(-e '/^[[:space:]]*(#|\/\/)/b') n v
         for n in "$@"; do
           [ -n "${!n:-}" ] || { echo "fill: $n has no value (check ~/wyse-values.env); $f not changed"; return 1; }
           v="$(printf '%s' "${!n}" | sed 's/[|&\\]/\\&/g')"; a+=(-e "s|\\b${n}\\b|${v}|g")
         done
         sudo sed -i -E "${a[@]}" "$f"; }
noph() { if sudo grep -nwE "$PH" "$1" | grep -vE '^[0-9]+:[[:space:]]*(#|//)'; then
           echo "PLACEHOLDER LEFT in $1"; return 1; else echo "OK  $1"; fi; }
```

**Check:** `echo "$GW_IP $LAN_IF $UPS01_IP"` prints your values.

## 4. Trim the install (Wyse)

### 4.1 Keep what the gateway needs

The minimal server metapackage depends on `cloud-init`, `multipath-tools`
and `open-iscsi`. Purging them removes the metapackage, so first mark the
packages to keep as manual. Otherwise a later `autoremove` could remove them.
`apt-mark` skips any that are not installed and says so.

```bash
sudo apt-mark manual openssh-server systemd-resolved apparmor dbus curl \
  unattended-upgrades snapd netplan.io chrony ubuntu-pro-client sudo sudo-rs
```

### 4.2 Purge unused software

```bash
dpkg -l cloud-init cloud-init-base multipath-tools open-iscsi lxd-installer modemmanager 2>/dev/null | awk '/^ii/{print $2}'
sudo apt-get purge cloud-init cloud-init-base multipath-tools open-iscsi
sudo apt-get purge lxd-installer modemmanager   # only those listed above
sudo rm -rf /etc/cloud /var/lib/cloud
apt-get -s autoremove | grep '^Remv' || echo "nothing to autoremove"
```

On 26.04, `cloud-init` is an empty package that depends on `cloud-init-base`,
which holds the software: purge both. Purging does not touch
`/etc/netplan/`, so the network keeps working until step 6 replaces its file.

Read the autoremove list. Run `sudo apt-get autoremove` only if it lists
nothing you need (`openssh-server`, `chrony` and the others from 4.1 must not
appear).

**Check:** `dpkg -l cloud-init cloud-init-base multipath-tools open-iscsi 2>/dev/null | grep ^ii` prints nothing.

### 4.3 Wireless drivers present?

```bash
lspci -nnk | grep -iA3 -E 'network|wireless'
lsusb
```

**Check:** only the Realtek Ethernet uses a driver (`r8169`). If a Wi-Fi or
Bluetooth device shows a driver that is not in
`config/etc/modprobe.d/wyse-gateway.conf`, add an `install <driver> /bin/false`
line for it there before step 6.3.

### 4.4 Advertising off

```bash
dpkg -s motd-news-config 2>/dev/null | grep -q 'Status: install ok installed' \
  && sudo install -m 0644 config/etc/default/motd-news /etc/default/motd-news \
  || echo "motd-news-config not installed: nothing to do"
sudo pro config set apt_news=false
```

**Check:** `grep ENABLED /etc/default/motd-news 2>/dev/null` shows `ENABLED=0`
or nothing. `pro config show | grep apt_news` shows `False`.

### 4.5 Apt settings

```bash
sudo install -m 0644 config/etc/apt/apt.conf.d/52wyse-gateway /etc/apt/apt.conf.d/
apt-config dump | grep -E 'Automatic-Reboot |Install-Recommends |Remove-Unused-Kernel'
```

**Check:** `Automatic-Reboot "false"`, `Install-Recommends "false"`,
`Remove-Unused-Kernel-Packages "true"`.

### 4.6 Swap in RAM only

```bash
sudo swapoff -a
sudo sed -i.bak-$(date +%F) -E '/^[^#].*[[:space:]]swap[[:space:]]/s/^/# /' /etc/fstab
sudo rm -f /swap.img
sudo apt-get install -y systemd-zram-generator
sudo install -m 0644 config/etc/systemd/zram-generator.conf /etc/systemd/zram-generator.conf
```

### 4.7 Mount options

```bash
grep -E '[[:space:]]/[[:space:]]' /etc/fstab
sudo sed -i -E 's#^([^#][^[:space:]]+[[:space:]]+/[[:space:]]+ext4[[:space:]]+)([^[:space:]]+)#\1\2,noatime#' /etc/fstab
echo 'tmpfs /tmp tmpfs defaults,nosuid,nodev,size=256M,mode=1777 0 0' | sudo tee -a /etc/fstab
sudo findmnt --verify
```

**Check:** `findmnt --verify` reports no errors. The root line now has
`noatime` once (run `grep -c noatime /etc/fstab`: 1).

### 4.8 Reboot and check

```bash
sudo systemctl reboot
```

After logging in again, repeat step 3.4, then:

```bash
swapon --show
findmnt / /tmp
```

**Check:** `swapon` lists `/dev/zram0` only; `/` shows `noatime`; `/tmp` is `tmpfs`.

## 5. Ubuntu Pro and Livepatch (Wyse)

```bash
sudo pro attach
```

It prints a code: enter it at `ubuntu.com/pro/attach`. The token never
touches the shell or Git.

```bash
sudo pro enable esm-infra esm-apps livepatch
sudo snap set system refresh.retain=2
sudo snap set system refresh.timer=mon,04:00-05:00
sudo apt-get update && sudo apt-get -y upgrade
```

Secure Boot (O5): Ubuntu's Livepatch FAQ says kernels from April 2021 onwards
carry Canonical's Livepatch key, so no MOK import should be needed on 26.04.
Only if `canonical-livepatch status --verbose` reports a module signature
problem:

```bash
sudo mokutil --import /snap/canonical-livepatch/current/keys/livepatch-kmod.x509
```

Then reboot and enrol the key at the blue MOK screen (Console).

**Check (T12):** run the T12 commands in section 17.

## 6. Network, sysctl and modules (Console)

Do this at the console: a netplan mistake cuts SSH.

### 6.1 Netplan

```bash
ls /etc/netplan/
sudo install -m 0600 config/etc/netplan/60-wyse.yaml /etc/netplan/60-wyse.yaml
fill /etc/netplan/60-wyse.yaml LAN_IF
noph /etc/netplan/60-wyse.yaml
sudo mkdir -p /root/netplan-installer && sudo mv /etc/netplan/50-cloud-init.yaml /etc/netplan/00-installer-config.yaml /root/netplan-installer/ 2>/dev/null
ls /etc/netplan/
sudo netplan try --timeout 120
```

Press Enter within 120 seconds if the network still works; otherwise netplan
puts the old files back by itself.

**Check:** `ip -br addr show "$LAN_IF"` shows `GW_IP` and a `fe80::` address.
`networkctl status "$LAN_IF" | grep -i state` shows `routable`.

### 6.2 Sysctl

```bash
sudo install -m 0644 config/etc/sysctl.d/60-wyse-gateway.conf /etc/sysctl.d/
sudo sysctl --system | grep -E 'forwarding|ip_forward|kptr|dmesg_restrict|bpf_disabled'
```

**Check:** `sysctl net.ipv6.conf.all.forwarding net.ipv4.ip_forward` prints `1`
and `0`. After a few seconds `ip -6 addr show "$LAN_IF"` still shows its
addresses (networkd accepts RAs because of `accept-ra: true`).

### 6.3 Kernel modules

```bash
sudo install -m 0644 config/etc/modprobe.d/wyse-gateway.conf /etc/modprobe.d/
sudo update-initramfs -u
```

**Check:** `modprobe -n -v btusb` prints `install /bin/false`.

## 7. Time (Wyse)

```bash
systemctl is-active chrony
dpkg -l systemd-timesyncd 2>/dev/null | grep ^ii || echo "timesyncd not installed"
sudo cp -a /etc/chrony/chrony.conf /etc/chrony/chrony.conf.ubuntu
sudo install -m 0644 config/etc/chrony/chrony.conf /etc/chrony/chrony.conf
fill /etc/chrony/chrony.conf UPS01_IP
noph /etc/chrony/chrony.conf
sudo chronyd -p -f /etc/chrony/chrony.conf >/dev/null && echo "config parses"
sudo systemctl restart chrony
```

Ubuntu 26.04's default `chrony.conf` reads the NTS pools from
`/etc/chrony/sources.d/ubuntu-ntp-pools.sources` and DHCP-supplied servers
from `/run/chrony-dhcp`. This file has neither directive, so neither is used (O4).

**Check:** after a minute, `chronyc -n sources` lists only `UPS01_IP`, marked
`^*`. `chronyc tracking` shows an offset under 100 ms.

## 8. SSH (Wyse)

Keep this session open until the check passes in a **second** session.

The installer may have written its own drop-in (`50-cloud-init.conf`), and
purging cloud-init does not remove it. Read it, then move every drop-in that
this repository does not supply to `/root`, so only `10-wyse-gateway.conf`
sets SSH policy.

```bash
ls -l /etc/ssh/sshd_config.d/
sudo cat /etc/ssh/sshd_config.d/*.conf 2>/dev/null
sudo mkdir -p /root/sshd-installer
sudo find /etc/ssh/sshd_config.d -maxdepth 1 -name '*.conf' ! -name '10-wyse-gateway.conf' \
  -exec mv -v {} /root/sshd-installer/ \;
sudo install -m 0644 config/etc/ssh/sshd_config.d/10-wyse-gateway.conf /etc/ssh/sshd_config.d/
fill /etc/ssh/sshd_config.d/10-wyse-gateway.conf GW_IP ADMIN_USER
noph /etc/ssh/sshd_config.d/10-wyse-gateway.conf
sudo sshd -t && echo "sshd config OK"
sudo systemctl daemon-reload
sudo systemctl restart ssh.socket
systemctl cat ssh.socket | grep -E 'ListenStream|FreeBind'
```

**Check:** `ls /etc/ssh/sshd_config.d/` lists only `10-wyse-gateway.conf`.
`sudo sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication|authenticationmethods) '`
shows `no`, `no` and `publickey`. From the Workstation, in a new terminal,
`ssh ADMIN_USER@GW_IP` works. `ssh -o PubkeyAuthentication=no ADMIN_USER@GW_IP`
is refused.

## 9. Firewall (Wyse)

```bash
sudo cp -a /etc/nftables.conf /etc/nftables.conf.ubuntu
sudo install -m 0755 config/etc/nftables.conf /etc/nftables.conf
fill /etc/nftables.conf LAN_IF MGMT_NET UPS01_IP HAOS_IP HAOS_MAC MESH_CLIENT_IP APPS01_IP MON01_IP
noph /etc/nftables.conf
sudo nft -c -f /etc/nftables.conf && echo "ruleset OK"
```

`apps-01` and `mon-01` do not exist yet, but `nft` needs real addresses: use
their planned DHCP reservations. Until those hosts exist, nothing else can
use those addresses, and every other source is dropped either way.

```bash
sudo install -D -m 0644 config/etc/systemd/system/nftables.service.d/10-wyse-gw.conf \
  /etc/systemd/system/nftables.service.d/10-wyse-gw.conf
sudo systemctl daemon-reload
```

Apply with a five-minute rollback timer, as on `ups-01`:

```bash
sudo systemd-run --on-active=5min --unit=nft-rollback /usr/sbin/nft delete table inet gw
sudo nft -f /etc/nftables.conf
```

From the Workstation, open a **new** SSH session to the Wyse. If it works:

```bash
sudo systemctl stop nft-rollback.timer
sudo systemctl enable --now nftables
sudo nft list tables
```

If it does not, wait five minutes: the timer deletes the table.

**Check:** `nft list tables` shows `table inet gw` (and nothing named
`filter` from Ubuntu's default file). `systemctl is-enabled nftables` is `enabled`.

## 10. Journal (Wyse)

```bash
sudo install -D -m 0644 config/etc/systemd/journald.conf.d/90-wyse.conf /etc/systemd/journald.conf.d/90-wyse.conf
sudo systemctl restart systemd-journald
journalctl --disk-usage
```

**Check:** `systemd-analyze cat-config systemd/journald.conf | grep SystemMaxUse` shows `200M`.

## 11. UPS: NUT secondary (Wyse; W8)

```bash
sudo apt-get install -y nut-client
sudo cp -a /etc/nut /root/nut-packaged
sudo install -m 0640 -o root -g nut config/etc/nut/nut.conf /etc/nut/nut.conf
sudo install -m 0640 -o root -g nut config/etc/nut/upsmon.conf /etc/nut/upsmon.conf
fill /etc/nut/upsmon.conf UPS01_IP
sudo install -D -m 0644 config/etc/systemd/system/nut-monitor.service.d/20-hardening.conf \
  /etc/systemd/system/nut-monitor.service.d/20-hardening.conf
sudo systemctl daemon-reload
sudo systemd-analyze verify nut-monitor.service
sudo nano /etc/nut/upsmon.conf
```

In the editor, on the `MONITOR` line, replace the word `NUT_PASSWORD` with the
password pasted from the password manager. Save and quit. Do not type the
password on a command line: `sudo` would log it.

```bash
noph /etc/nut/upsmon.conf
sudo systemctl enable --now nut-monitor
sudo journalctl --since -15min --no-pager | grep 'COMMAND=' | tail -n 20
```

The last command shows what `sudo` logged for this step (`sudo` and `sudo-rs`
both log `COMMAND=` lines): the commands above, and no password.

**Check (first half of T14):** `upsc ups@"$UPS01_IP" ups.status` prints `OL`.
`journalctl -u nut-monitor -n 5` shows a login to `ups@203.0.113.105` with no
error. `sudo ls -l /etc/nut/upsmon.conf` shows `-rw-r----- root nut`.
`systemctl show -p NoNewPrivileges,ProtectSystem nut-monitor` shows `yes` and
`strict`.

The sandbox (D-I22) leaves `upsmon` able to do one privileged thing: ask
systemd to shut the Wyse down. The second half of T14 proves that on the
real UPS. If the Wyse does not shut down in T14, remove
`/etc/systemd/system/nut-monitor.service.d/20-hardening.conf`, run
`sudo systemctl daemon-reload && sudo systemctl restart nut-monitor`, repeat
T14, and record the result in `docs/decisions.md`.

## 12. Metrics and health collector (Wyse)

```bash
sudo apt-get install -y prometheus-node-exporter jq
sudo install -m 0644 config/etc/default/prometheus-node-exporter /etc/default/prometheus-node-exporter
fill /etc/default/prometheus-node-exporter GW_IP
noph /etc/default/prometheus-node-exporter
sudo install -D -m 0644 config/etc/systemd/system/prometheus-node-exporter.service.d/10-wyse.conf \
  /etc/systemd/system/prometheus-node-exporter.service.d/10-wyse.conf
sudo install -D -m 0644 config/etc/systemd/system/prometheus-node-exporter.service.d/20-hardening.conf \
  /etc/systemd/system/prometheus-node-exporter.service.d/20-hardening.conf
sudo install -m 0755 health/wyse-health-collector /usr/local/sbin/wyse-health-collector
sudo install -m 0644 health/wyse-health.service health/wyse-health.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemd-analyze verify prometheus-node-exporter.service wyse-health.service wyse-health.timer
sudo systemctl restart prometheus-node-exporter
sudo systemctl enable --now wyse-health.timer
```

`--no-install-recommends` is already the default (step 4.5), so the
`prometheus-node-exporter-collectors` timers are not installed.

**Check:** after a minute, `curl -s http://"$GW_IP":9100/metrics | grep -E '^node_textfile_scrape_error|^wyse_ups_status|^wyse_efi|^wyse_firewall_loaded'`
shows `node_textfile_scrape_error 0`, `wyse_ups_status{status="OL"} 1`,
`wyse_efi_fallback_current 1` and `wyse_firewall_loaded 1`. (Run this curl on
the Wyse: port 9100 is open to `mon-01` only.) Run it twice more: the exporter
must still be `active` (`systemctl is-active prometheus-node-exporter`). A
sandbox that is too tight stops it on the first scrape (D-I24).

**Check, end of the no-radio build:** run T2 (partly), T3, T9 (time only),
T11, T12, T13 and the first half of T14 from section 17. They must pass before
any radio moves.

---

## 13. Radio discovery and names (Wyse; inside M1–M4)

Run this each time a radio has just been plugged in (`docs/migration.md` says when).

### 13.1 Identify the radio

```bash
for d in /dev/ttyUSB* /dev/ttyACM*; do [ -e "$d" ] || continue; echo "== $d"
  udevadm info -q property -n "$d" | grep -E '^(ID_VENDOR_ID|ID_MODEL_ID|ID_SERIAL_SHORT|ID_MODEL|ID_PATH)='; done
lsusb
```

| Radio | Placeholders to record |
|---|---|
| Zigbee coordinator | `ZIGBEE_VID`, `ZIGBEE_PID`, `ZIGBEE_SERIAL` |
| Thread RCP (ESP32-C6) | `THREAD_VID`, `THREAD_PID`, `THREAD_SERIAL` |
| Meshtastic node | `MESH_VID`, `MESH_PID`, `MESH_SERIAL` |

Add them to `~/wyse-values.env` and reload it (`set -a; . ~/wyse-values.env; set +a`).
If a radio shows no `ID_SERIAL_SHORT`, or the same one as another radio, use
the port form described at the top of the rules file, and label that port.

### 13.2 Install the rules (first time), fill one radio's line

```bash
[ -f /etc/udev/rules.d/90-wyse-radios.rules ] || \
  sudo install -m 0644 config/etc/udev/rules.d/90-wyse-radios.rules /etc/udev/rules.d/
fill /etc/udev/rules.d/90-wyse-radios.rules ZIGBEE_VID ZIGBEE_PID ZIGBEE_SERIAL   # the radio you just plugged in
sudo udevadm verify /etc/udev/rules.d/90-wyse-radios.rules
sudo udevadm control --reload
sudo udevadm trigger --subsystem-match=tty
ls -l /dev/radio/
```

The rules file keeps placeholders for the radios not yet moved, so `noph`
fails on it until M4: that is expected.

**Check:** `/dev/radio/<name>` points at the radio's tty, group `dialout`.

## 14. Serial radios: Zigbee and Meshtastic (Wyse; M1, M4)

### 14.1 Install ser2net (first time)

```bash
sudo apt-get install -y ser2net
sudo systemctl disable --now ser2net
sudo cp -a /etc/ser2net.yaml /etc/ser2net.yaml.ubuntu
sudo install -m 0644 config/etc/ser2net.yaml /etc/ser2net.yaml
fill /etc/ser2net.yaml GW_IP HAOS_IP MESH_CLIENT_IP ZIGBEE_LINE
noph /etc/ser2net.yaml
sudo install -D -m 0644 config/etc/systemd/system/ser2net.service.d/10-wyse.conf \
  /etc/systemd/system/ser2net.service.d/10-wyse.conf
sudo systemctl daemon-reload
sudo systemd-analyze verify ser2net.service
```

`ser2net` opens a radio only when its client connects, so it can run while
the Meshtastic node is not yet plugged in.

### 14.2 Start

```bash
sudo systemctl enable --now ser2net
ss -tlnp | grep -E ':6638|:4403'
```

**Check:** both ports listen on `GW_IP` only. `systemctl show ser2net -p DynamicUser,Restart`
shows `DynamicUser=yes` and `Restart=on-failure`. T4 and T7 follow in the migration.

## 15. Thread border router and ADS-B (Wyse; M2, M3)

### 15.1 Thread: install the agent (M2)

```bash
sha256sum ~/otbr-agent_2026.12.0+wyse2_amd64.deb
```

It must equal the SHA-256 in `otbr/SHA256SUMS` (step 0.4). If it does not,
stop. Then:

```bash
sudo apt-get install -y ~/otbr-agent_2026.12.0+wyse2_amd64.deb
sudo install -m 0644 config/etc/default/otbr-agent /etc/default/otbr-agent
fill /etc/default/otbr-agent LAN_IF GW_IP RCP_BAUD
noph /etc/default/otbr-agent
sudo install -D -m 0644 config/etc/systemd/system/otbr-agent.service.d/10-wyse.conf \
  /etc/systemd/system/otbr-agent.service.d/10-wyse.conf
sudo systemctl daemon-reload
sudo systemd-analyze verify otbr-agent.service
otbr-agent --version
systemctl show otbr-agent -p Restart,RestartPreventExitStatus
```

If the add-on used hardware flow control, add `&uart-flow-control` straight
after the baud rate in `/etc/default/otbr-agent`.

**Check:** `otbr-agent --version` prints `v2026.12.0`. The last command prints
`Restart=on-failure` and `RestartPreventExitStatus=` with nothing after the
equals sign: the agent is started again even after the kernel kills it for
using too much memory (D-I30).

### 15.2 Thread: start and load the dataset (M2 step 4)

```bash
sudo systemctl enable --now otbr-agent
sleep 10
sudo ot-ctl state
```

If the state is not `disabled`, run `sudo ot-ctl thread stop` first: the
agent accepts a new active dataset only while Thread is stopped. Then load the
dataset hex exported in M2 step 1.

The hex holds the Thread network key. `read -s` keeps it off the screen and out
of the shell history. It then goes to the agent's REST API on **standard
input**, from the admin user, without `sudo`. So it is never on a command line,
in `ps` or in the `sudo` log. It is never saved in this repository. The
request goes to the gateway's own address, which the kernel routes over `lo`
(nftables accepts `lo`), and does not leave the Wyse.

```bash
read -rsp 'Active dataset hex: ' DS; echo
printf '%s' "$DS" | tr -d '[:space:]' | curl -sS --fail-with-body -X PUT \
  -H 'Content-Type: text/plain' --data-binary @- \
  "http://${GW_IP}:8081/node/dataset/active" -o /dev/null -w 'HTTP %{http_code}\n'
unset DS
sudo ot-ctl ifconfig up
sudo ot-ctl thread start
sleep 120
sudo ot-ctl state
sudo ot-ctl dataset active | grep -E 'Ext PAN ID|Network Name|Channel:'
sudo ot-ctl br omrprefix
ss -tlnp | grep ':8081'
```

**Check:** the `curl` line printed `HTTP 200` or `HTTP 201`; state `leader`;
extended PAN ID, name and channel match the export; REST listens on
`GW_IP:8081` only; `sudo journalctl --since -15min --no-pager | grep 'COMMAND='`
shows no dataset hex. Record the OMR prefix for the Proxmox
firewall rule on the `haos` NIC (M2 step 5). T5 and T6 follow in the migration.

### 15.3 Thread: sandbox the agent (after T5 passes)

```bash
sudo install -m 0644 config/etc/systemd/system/otbr-agent.service.d/20-hardening.conf \
  /etc/systemd/system/otbr-agent.service.d/20-hardening.conf
sudo systemctl daemon-reload
sudo systemctl restart otbr-agent
sleep 60
sudo ot-ctl state
```

**Check:** state returns to `leader` and T5 passes again. If the agent fails,
`sudo rm /etc/systemd/system/otbr-agent.service.d/20-hardening.conf`, reload,
restart, and note the error from `journalctl -u otbr-agent -n 50` in
`docs/decisions.md` (D-I9).

### 15.4 ADS-B: install readsb (M3)

```bash
sudo apt-get install -y readsb rtl-sdr
sudo systemctl disable --now readsb
sudo cp -a /etc/default/readsb /etc/default/readsb.ubuntu
sudo install -m 0644 config/etc/default/readsb /etc/default/readsb
fill /etc/default/readsb GW_IP LAT LON
noph /etc/default/readsb
sudo install -D -m 0644 config/etc/systemd/system/readsb.service.d/10-wyse.conf \
  /etc/systemd/system/readsb.service.d/10-wyse.conf
sudo install -m 0644 config/etc/systemd/system/rtl-tcp.service /etc/systemd/system/rtl-tcp.service
fill /etc/systemd/system/rtl-tcp.service GW_IP
noph /etc/systemd/system/rtl-tcp.service
sudo systemctl daemon-reload
sudo systemd-analyze verify readsb.service rtl-tcp.service
```

Plug in the SDR (M3), then:

```bash
lsmod | grep -E 'dvb_usb_rtl28xxu|rtl2832' || echo "DVB driver not loaded: good"
sudo systemctl enable --now readsb
sleep 60
ss -tlnp | grep -E ':3000[0-9]|:30047|:30104'
journalctl -u readsb -n 20 --no-pager
jq '.last1min.messages, .aircraft_with_pos' /run/readsb/stats.json
```

**Check:** only 30005 and 30047 listen, both on `GW_IP`. The journal shows
the tuner found and `location accuracy: rounded to 2 decimals`. Messages rise
over a few minutes. `rtl-tcp.service` stays disabled. To use `rtl_tcp` for ad
hoc work, add a temporary nftables rule for TCP 1234 from one host, then
`sudo systemctl start rtl-tcp` (which stops readsb). Afterwards
`sudo systemctl start readsb` and remove the rule.

## 16. USB lock-down (Wyse; after M4)

Do this when all four radios are plugged into their final ports and every
test so far passes. Unplug any keyboard first: the policy blocks keyboards.

```bash
lsusb
sudo apt-get install -y usbguard
sudo systemctl stop usbguard
sudo install -m 0600 config/etc/usbguard/usbguard-daemon.conf /etc/usbguard/usbguard-daemon.conf
sudo sh -c 'usbguard generate-policy -p > /etc/usbguard/rules.conf'
sudo chmod 0600 /etc/usbguard/rules.conf
sudo cat /etc/usbguard/rules.conf
```

`-p` writes each device's ID, serial and port. Read every line: you should
see the internal hubs, the Realtek USB devices of the board if any, and the
four radios. There must be no keyboard, mouse or storage device.

```bash
sudo systemctl enable --now usbguard
sudo usbguard list-devices
```

**Check:** every listed device shows `allow`. Plug in a USB stick: it shows
`block` and no `sd*` device appears. Copy `/etc/usbguard/rules.conf` back to the
repository as `config/etc/usbguard/rules.conf` (it holds no secrets).

**Recovery:** SSH from MGMT, or the BIOS password and a USB boot.

## 17. Acceptance tests

| # | Test | Commands | Pass |
|---|---|---|---|
| T1 | Hardware | `lsusb`; after 30 minutes of SDR streaming and one Meshtastic transmission: `sudo dmesg -T \| grep -iE 'over-current\|reset\|disconnect'` | Four radios present; no over-current or unexpected reset; an unlisted USB stick is blocked (section 16) |
| T2 | Listeners | `ss -tlnp` | 6638, 4403, 8081, 30005, 30047, 9100 and 22 on `GW_IP` only; nothing else except mDNS (UDP 5353) |
| T3 | Firewall | From a non-consumer host in the VLAN: `nc -vz -w3 GW_IP <port>` for each port above | Every probe times out. Drops reach `journalctl -k \| grep nft-in-drop` (at most 5 lines a minute, D-I21), and `wyse_firewall_dropped_packets_total{chain="input"}` rises by at least the number of probes. These probes cannot kick a session: nftables and `remaddr` stop them before ser2net accepts |
| T4 | Zigbee | HA: ZHA shows the coordinator and every device; toggle one; reboot the Wyse | Devices answer; no re-pair; HA reconnects by itself |
| T5 | Thread | Wyse: `sudo ot-ctl state`; HA terminal: `ip -6 route \| grep <OMR prefix>`; toggle each Matter device; reboot the Wyse | `leader`; route via the Wyse's `fe80::` address; every device answers within 5 minutes after the reboot, no action in HA |
| T6 | Forward filter | From a non-HAOS host: `ping -6 -c3 <a Thread device's OMR address>`; Wyse: `journalctl -k \| grep nft-fwd-drop` | Dropped and logged; from HAOS it answers |
| T7 | Meshtastic | Consumer: `meshtastic --host GW_IP --info` | Node and channels print. If the node rebooted on connect, see migration M4 |
| T8 | ADS-B | Consumer: `nc GW_IP 30005 \| head -c 64 \| xxd`; `nc GW_IP 30047 \| head -n 2` | Beast frames (`1a` escapes) and JSON lines; 30001 and 30004 closed |
| T9 | Observability | `chronyc -n sources`; `chronyc tracking`; from phase 8, unplug the SDR | Only `UPS01_IP`, offset under 100 ms; from phase 8, a phone alert within 3 minutes |
| T10 | Cold boot | Power off at the wall, power on | All T2 listeners return; Thread `leader`; readsb decoding; `nft list tables` shows `inet gw` |
| T11 | Hardening | The checklist below; `usg audit cis_level1_server` once a 26.04 profile exists | Every line passes |
| T12 | Pro and Livepatch | `pro status`; `sudo canonical-livepatch status --verbose` | `esm-infra`, `esm-apps`, `livepatch` enabled; kernel supported; patches applied or none due |
| T13 | Footprint | `df -h /`; `swapon --show`; `journalctl --disk-usage` | `/` under 60%; zram only; journal under 200 MB |
| T14 | Power | `upsc ups@UPS01_IP ups.status`; during `ups-01` test 2 (`upsmon -c fsd` on the Pi) | `OL`; the Wyse shuts down cleanly (`journalctl -b -1 -n 30` after restart shows `upsmon` starting the shutdown) and starts again when power returns |

T14 also tests `ups-01`: the Wyse starts again only if the UPS cuts its output
and restores it. That needs `ups-01`'s primary to send the UPS its shutdown
command at the end of a forced shutdown, and the BIOS set to power on after
AC loss (step 1).

### T11 hardening checklist

```bash
sudo sshd -T | grep -E '^(listenaddress|permitrootlogin|passwordauthentication|allowusers|allowtcpforwarding|x11forwarding) '
sudo sysctl net.ipv4.ip_forward net.ipv6.conf.all.forwarding kernel.kptr_restrict kernel.dmesg_restrict kernel.unprivileged_bpf_disabled fs.suid_dumpable
sudo nft list tables
sudo aa-status | head -3
systemd-analyze security --no-pager | grep -E '^(ser2net|readsb|otbr-agent|prometheus-node-exporter|nut-monitor)\.service'
systemctl list-units --type=service --state=running --no-legend | awk '{print $1}'
resolvectl status | grep -E 'LLMNR|mDNS' | head -2
for f in /etc/ser2net.yaml /etc/nftables.conf /etc/chrony/chrony.conf /etc/default/readsb \
         /etc/default/otbr-agent /etc/default/prometheus-node-exporter /etc/nut/upsmon.conf \
         /etc/netplan/60-wyse.yaml /etc/ssh/sshd_config.d/10-wyse-gateway.conf \
         /etc/udev/rules.d/90-wyse-radios.rules /etc/systemd/system/rtl-tcp.service; do noph "$f"; done
```

Pass: SSH on `GW_IP`, keys only, no root, no forwarding; IPv4 forwarding 0,
IPv6 forwarding 1, the four kernel settings 2, 1, 1, 0; only `inet gw`;
AppArmor loaded; exposure at or under these limits: `ser2net` 2.5, `readsb`
2.5, `otbr-agent` 4.5, `prometheus-node-exporter` 2.5, `nut-monitor` 3.0
(`docs/components.md`, section 2); running services
are only those in architecture §4 (plus systemd's own and `usbguard`);
`-LLMNR -mDNS`; every file `OK`.

---

## 18. Operations

### Planned reboot (once a month, or when Livepatch coverage ends)

```bash
curl -s http://"$GW_IP":9100/metrics | grep -E '^wyse_(reboot_required|livepatch_info)'
sudo canonical-livepatch status
```

Tell HA users that Zigbee and Thread will pause for about two minutes, then:

```bash
sudo systemctl reboot
```

**Check:** T10's checks pass without a power cycle.

### Logs

```bash
journalctl -u ser2net -u otbr-agent -u readsb -u nut-monitor -f
journalctl -k | grep -E 'nft-(in|fwd)-drop'
curl -s http://"$GW_IP":9100/metrics | grep '^wyse_firewall'
```

The kernel log holds at most 5 dropped packets a minute for each chain. The
counters count every dropped packet (D-I21).

### Changing a configuration file

Edit it in this repository, run `tools/validate-offline.sh`, copy it, then
repeat that file's step here (install, `fill`, `noph`, validate, restart).

### Moving a pinned input (Workstation)

Nothing here follows upstream by itself, on purpose. `tools/ci/pins-report.sh`
lists what is pinned next to the newest upstream release; the weekly
workflow prints the same list. Dependabot proposes new GitHub Actions only.

| Pin | To move it |
|---|---|
| ot-br-posix and its submodules (`otbr/PINNED`) | Set the tag, its commit, the five submodule commits and the bundled libraries' release numbers. Build twice (`otbr/README.md`): both builds must give the same SHA-256. Record it in `otbr/SHA256SUMS`. Install on the Wyse as in step 15.1, in an HA outage window |
| Base image digest and archive snapshot (`otbr/PINNED`) | Same as above: the package's SHA-256 changes with the toolchain |
| Ubuntu ISO and installer schema (`iso/PINNED`) | `iso/README.md`, "When Ubuntu publishes a new point release" |
| Test tools (`tools/ci/tools.lock`) | Download the release, compare it with the project's published checksums, then record version, checksum and URL together |

After any of them: `tests/run.sh all`, and a line in `CHANGELOG.md`.

If the weekly scan fails, it names the cause. A new High or Critical
finding in a bundled library: read it against the pinned sources and record
the answer in `tools/sbom/grype.yaml`, whose header gives the two forms an
answer can take. A lapsed acceptance: look at the finding again. Moving
ot-br-posix to a release with the fix is the cure, and the check then names
the entries to remove. Four findings are accepted until 12 March 2027
(D-I30).

### Reloading the firewall

Loading `/etc/nftables.conf` recreates `table inet gw`, which empties the
learnt `haos6` set. Until HAOS next sends to the Thread mesh, unsolicited
Thread → HAOS traffic (Matter reports after conntrack expiry) is dropped.
Reload only in an announced window, then toggle one Matter device from HA and
re-run T5.

### Radio firmware updates and replacement radios (USBGuard)

USBGuard allows each radio by its USB ID, serial and port. A radio in its
bootloader (for example an ESP32 during a Meshtastic or RCP firmware update)
shows a different ID and is **blocked**. So is a replacement radio, or a radio
moved to another port. Keyboards are blocked too, so all of this is done over
SSH from MGMT:

```bash
sudo usbguard list-devices --blocked
sudo usbguard allow-device <id>          # this boot only
```

For a permanent change (new radio or port), regenerate and review the policy
as in section 16, and copy the new `rules.conf` back to this repository. If
SSH is lost, the recovery path is the BIOS password and a USB boot.

### Secrets

Never put a secret on a `sudo` command line: `sudo` logs it (section 0.1).
Paste secrets into an editor run with `sudo`, or send them on standard input
to a command that does not need `sudo`, as in steps 11 and 15.2.

### Rollback per service

| Service | Rollback |
|---|---|
| Firewall | `sudo systemctl stop nftables` deletes `inet gw` only |
| ser2net | `sudo systemctl disable --now ser2net` |
| otbr-agent | `sudo systemctl disable --now otbr-agent`; move the RCP back (migration rollback) |
| readsb | `sudo systemctl disable --now readsb` |
| Netplan | Move the files from `/root/netplan-installer/` back, `sudo netplan apply` (Console) |
| chrony | `sudo cp /etc/chrony/chrony.conf.ubuntu /etc/chrony/chrony.conf`, restart |
| A service sandbox (`nut-monitor`, node exporter, `otbr-agent`) | Remove that unit's `20-hardening.conf` from `/etc/systemd/system/<unit>.service.d/`, `sudo systemctl daemon-reload`, restart the unit. Record why in `docs/decisions.md` |
