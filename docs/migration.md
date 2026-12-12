# Migration: radios onto the Wyse (M1–M4)

Updated for architecture v2.0 from design v1.1 §10. 12 December 2026.

Recommended timing (W1): **phase 0, before the Proxmox host's hardware
window.** Then:

- no USB passthrough is left on the host when it is rebuilt (the `haos` VM,
  the ADS-B container);
- the Zigbee coordinator and the Thread leader stay powered through the
  host's downtime, because the Wyse is on the UPS and needs nothing on that
  host;
- at phase 5 the new `haos` is a plain restore that keeps `socket://GW_IP:6638`
  and `http://GW_IP:8081`.

`HAOS_VMID` and `ADSB_CTID` stand for two Proxmox guest IDs: the Home
Assistant VM, and the container that ran the ADS-B software. Put your own
IDs in their place before you run a command.

**Before any window:** `ups-01` is live (time and NUT). The Wyse has passed
runbook sections 0–12 and their checks (T2 partly, T3, T9 time, T11–T14).
Its switch port is in HA/IoT. HA's IPv6 is on (HA: Settings → System →
Network, IPv6 automatic).

Secrets in this procedure (Zigbee backup, Thread dataset, Meshtastic
configuration) go to the password manager or offline kit, and to OpenBao KV
from phase 3. Never into this repository: `.gitignore` blocks the usual names,
but do not rely on it.

---

## M1–M2: Zigbee and Thread (one HA outage, about 30 minutes)

### 1. Back up and record (HA, Proxmox)

1. HA: Settings → System → Backups: full backup, encrypted, copied off the VM.
2. HA: Settings → Devices & services → Zigbee Home Automation → Configure →
   download the coordinator backup. Note the radio type, serial path, baud
   rate and flow control shown there. Baud and framing become `ZIGBEE_LINE`.
3. HA: the OpenThread Border Router add-on's Configuration tab: note the baud
   rate and hardware flow control. The baud becomes `RCP_BAUD`.
4. HA terminal (Terminal & SSH add-on): export the active Thread dataset.

   ```bash
   curl -s -H 'Accept: text/plain' http://core-openthread-border-router:8081/node/dataset/active
   ```

   The hex string holds the Thread network key. Copy it straight into the
   password manager. Also note the network name, channel and extended PAN ID
   shown on HA's Thread page.
5. Proxmox: record the passthrough entries.

   ```bash
   qm config HAOS_VMID | grep -E '^usb[0-9]+:'
   ```

**Check:** the backups are off the VM; the dataset is in the password
manager; the `usbN` lines are written down.

### 2. Stop the old radio users (HA, Proxmox)

1. HA: OpenThread Border Router add-on: turn off "Start on boot", then Stop.
   Leave it installed (rollback).
2. Proxmox:

   ```bash
   qm shutdown HAOS_VMID && qm wait HAOS_VMID
   qm set HAOS_VMID --delete usb0,usb1      # the usbN entries recorded above
   qm config HAOS_VMID | grep -E '^usb[0-9]+:' || echo "no USB passthrough left"
   ```

### 3. Move the radios (Console at the Wyse)

Plug the Zigbee stick into rear USB 2.0 #1 and the Thread RCP into rear
USB 2.0 #2, each on an extension of at least 1 m, kept at least 1 m apart
(design v1.1 §2).

### 4. Start the Wyse services (Wyse)

1. Runbook 13.1–13.2 for the Zigbee stick, then again for the Thread RCP.
   If the RCP shows up as `ttyACM` with VID `303a` (the ESP32-C6's own USB),
   note it: that path has shown unrecoverable spinel timeouts on some hosts
   (open item O8). If the board also has a USB-UART bridge port and that is
   what the VM used, use the same port here.
2. Runbook 14.1–14.2 (ser2net). Port 6638 listens.
3. Runbook 15.1–15.2 (otbr-agent, dataset). State `leader`.

**Check:** `ls -l /dev/radio/` shows `zigbee` and `thread`;
`sudo ot-ctl state` is `leader`; `ss -tln | grep -E ':6638|:8081'` shows both on `GW_IP`.

### 5. Proxmox firewall on the `haos` NIC (Proxmox)

Only if the Proxmox firewall is on for that NIC. Add to
`/etc/pve/firewall/HAOS_VMID.fw` (back it up first), using the OMR prefix from
runbook 15.2:

```
[RULES]
IN ACCEPT -source fe80::/10 -p ipv6-icmp -log nolog
IN ACCEPT -source fe80::/10 -p udp -dport 5353 -log nolog
IN ACCEPT -source GW_IP -p udp -dport 5353 -log nolog
IN ACCEPT -source <OMR prefix>/64 -p udp -log nolog
OUT ACCEPT -dest GW_IP -p tcp -dport 6638,8081,4403 -log nolog
OUT ACCEPT -dest <OMR prefix>/64 -p udp -log nolog
```

**Check:** `pve-firewall compile 2>&1 | grep -i error` prints nothing.

### 6. Reconnect Home Assistant (Proxmox, HA)

```bash
qm start HAOS_VMID
```

1. ZHA: Settings → Devices & services → Zigbee Home Automation → Configure →
   Reconfigure → "Re-configure the current radio". Serial path, entered by
   hand: `socket://GW_IP:6638`. Radio type as before. No restore is needed:
   it is the same stick with its own network settings. Baud on a socket path
   is ignored; the Wyse sets it.
2. Thread: Settings → Devices & services. Delete the OpenThread Border Router
   entry that pointed at the add-on. Add the integration "OpenThread Border
   Router" with the URL `http://GW_IP:8081`. On the Thread page, the network
   should show the same name and extended PAN ID; make it the preferred network.
3. Android companion app: sync the Thread credentials from HA (Settings →
   Companion app → Troubleshooting, in current app versions).

### 7. Test

Run **T4**, **T5** and **T6** (runbook section 17). When T5 passes, run
runbook 15.3 (otbr-agent sandbox) and T5 again.

**Rollback (keep possible for 14 days):** shut down VM HAOS_VMID; on the Wyse
`sudo systemctl disable --now ser2net otbr-agent`; move both radios back;
`qm set HAOS_VMID --usb0 <recorded value>` (and `usb1`); start the VM; start the
add-on and turn "Start on boot" back on; set the ZHA path back to the
recorded one; delete the Wyse OTBR entry and let the add-on's entry return.

---

## M3: SDR (the ADS-B container)

1. Proxmox: record and remove the SDR passthrough.

   ```bash
   pct config ADSB_CTID | grep -E '^(dev[0-9]+|lxc\.)'
   cp -a /etc/pve/lxc/ADSB_CTID.conf /root/ADSB_CTID.conf.bak-$(date +%F)
   ```

   Stop the ADS-B software inside that container, then `pct shutdown ADSB_CTID`. Remove
   the SDR's `devN` entry (`pct set ADSB_CTID --delete dev0`) or its `lxc.` lines
   (edit `/etc/pve/lxc/ADSB_CTID.conf`). `pct start ADSB_CTID`.
2. Plug the SDR into the Wyse's front USB 3.0 port (design v1.1 §2).
3. Wyse: runbook 15.4.
4. W3: until `apps-01` exists (phase 12), either accept the gap (recommended:
   Tier 2, low criticality), or let the old container's ADS-B software read
   `GW_IP:30005` as a Beast input until it retires. For the second, use
   that container's address as `APPS01_IP` now (runbook step 9), and change it to
   `apps-01` at phase 12.

**Check:** **T8** from the chosen consumer, or on the Wyse:
`jq '.last1min.messages' /run/readsb/stats.json` rises above zero.

**Rollback:** `sudo systemctl disable --now readsb`, move the SDR back,
restore `/etc/pve/lxc/ADSB_CTID.conf` from the copy.

---

## M4: Meshtastic node

1. From a host with the Meshtastic CLI, while the node is still on its old
   host: `meshtastic --export-config > meshtastic-backup-$(date +%F).yaml`.
   It holds the channel keys: move it to the offline kit and delete the copy.
2. Plug the node into the Wyse's front USB 2.0 port; keep its 868 MHz antenna
   away from the ADS-B antenna.
3. Wyse: runbook 13.1–13.2 for the node. ser2net is already running.
4. Consumer (W2: HA's Meshtastic integration): TCP host `GW_IP`, port 4403.
5. Run **T7**. If the node reboots each time a client connects, edit
   `/etc/ser2net.yaml`: add `,rts=off,dtr=off` (in that order) to the end of
   the Meshtastic connector line, `sudo systemctl restart ser2net`, test again,
   and record it in `docs/decisions.md`.
6. All four radios are now on the Wyse: run runbook section 16 (USBGuard),
   then **T1**, **T2** and **T10**.

---

## Phase 5: the new `haos` VM

The rebuilt VM keeps the old IP and NIC MAC (set the MAC in the VM's
hardware settings). If either changes, update `HAOS_IP` / `HAOS_MAC` in
`~/wyse-values.env`, reinstall and refill `/etc/nftables.conf` and
`/etc/ser2net.yaml` (runbook 9 and 14.1), and repeat T4–T6. IPv6 stays on in
HAOS, and step 5's NIC rules go onto the new VM.
