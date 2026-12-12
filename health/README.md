# Health collector

`wyse-health-collector` reports the gateway's health to node exporter's
textfile collector. `wyse-health.timer` runs it every 30 seconds (first run
60 seconds after boot). It reads state only and **never connects to a radio
port**: a test connection to ser2net would take the session from the consumer
(`kickolduser`).

| File | Installed as | Mode |
|---|---|---|
| `wyse-health-collector` | `/usr/local/sbin/wyse-health-collector` | 0755 root |
| `wyse-health.service` | `/etc/systemd/system/wyse-health.service` | 0644 root |
| `wyse-health.timer` | `/etc/systemd/system/wyse-health.timer` (enabled) | 0644 root |

Runbook step 12 installs them. It runs as root, with a light sandbox, because
it reads `ot-ctl`'s root-only socket, `/boot/efi` and the nftables counters,
and calls the Livepatch snap (D-I8). It needs `jq` (installed in step 12),
`ss`, `nft`, `upsc` (from `nut-client`) and `ot-ctl` (from the `otbr-agent`
package). Each is optional at run time. Without `jq`, `upsc` or `ot-ctl`, the
metrics that need it are left out or report `unavailable`/`unknown`. Without
`ss`, every listener and consumer metric reads 0. Without `nft` or `jq`,
`wyse_firewall_loaded` reads 0.

## Output

- `/var/lib/prometheus/node-exporter/wyse.prom`: the metrics below. Written
  to a temporary file in the same directory, then renamed, so node exporter
  never reads half a file.
- `/var/lib/prometheus/node-exporter/readsb.prom`: readsb's own
  `/run/readsb/stats.prom`, copied as is; removed when readsb is not running.
- `/run/wyse-health/livepatch.prom`: Livepatch state, cached for 10 minutes
  because `canonical-livepatch status` is slow.

## Metrics

All are gauges, except `wyse_firewall_dropped_packets_total`, a counter.

| Metric | Labels | Value | Source |
|---|---|---|---|
| `wyse_radio_present` | `radio` = `zigbee`, `thread`, `meshtastic`, `sdr` | 1 present, 0 missing | `/dev/radio/<name>`; the SDR by USB ID `0bda:2838` or `0bda:2832` in `/sys/bus/usb/devices` |
| `wyse_listener_up` | `service`, `port` | 1 if a TCP listener exists on the port | `ss -tln` |
| `wyse_consumer_connected` | `service`, `port` | established TCP sessions on the port | `ss -tn state established` |
| `wyse_otbr_state` | `state` = `disabled`, `detached`, `child`, `router`, `leader`, `unavailable` | always 1; the label carries the role | `ot-ctl state` |
| `wyse_otbr_neighbours` | none | Thread neighbours of the border router | `ot-ctl neighbor list` |
| `wyse_readsb_messages_last1min` | none | Mode S messages decoded in the last minute | `/run/readsb/stats.json`, `.last1min.messages` |
| `wyse_readsb_aircraft_with_pos` | none | aircraft with a position now | `/run/readsb/stats.json`, `.aircraft_with_pos` |
| `wyse_reboot_required` | none | 1 if a package update needs a reboot | `/run/reboot-required` |
| `wyse_livepatch_info` | `supported`, `state` | always 1; labels from Livepatch, `unknown` if unreadable | `canonical-livepatch status --format json` (field names confirmed only in T12) |
| `wyse_efi_fallback_current` | none | 1 if `EFI/BOOT/BOOTX64.EFI` equals the installed shim | `/boot/efi` |
| `wyse_ups_status` | `status` = each flag (`OL`, `OB`, `LB`, …) or `unreachable` | 1 per flag set | `upsc ups@UPS01_IP ups.status` |
| `wyse_firewall_loaded` | none | 1 if `table inet gw` is loaded, 0 if it is missing | `nft -j list table inet gw` |
| `wyse_firewall_dropped_packets_total` | `chain` = `input`, `forward` | packets dropped by counted drop rules, summed per chain. Starts again from 0 when the ruleset is reloaded | the same; absent while the table is missing |
| `wyse_collector_last_run_seconds` | none | Unix time of the run | the collector |

`service` and `port` pairs: `zigbee` 6638, `meshtastic` 4403, `otbr_rest`
8081, `readsb_beast` 30005, `readsb_json` 30047, `node_exporter` 9100,
`ssh` 22.

**Names differ from design v1.1 §7** (`wyse_readsb_messages_total`,
`wyse_otbr_role`); the table above is what the collector exports (D-I20).

## Proposed alert rules for `mon-01` (phase 8)

The alerts of design v1.1 §7, written against the metrics above. **Proposed
and not yet tested**: check each on `mon-01` with `promtool check rules` and
`promtool test rules` before you rely on it.

| Alert (v1.1 §7) | Severity | Expression | For |
|---|---|---|---|
| Zigbee or Thread radio missing | critical | `wyse_radio_present{radio=~"zigbee\|thread"} == 0` | 2m |
| Consumer disconnected | warning | `wyse_consumer_connected{service=~"zigbee\|meshtastic"} == 0` | 5m |
| OTBR not leader or router | critical | `wyse_otbr_state{state!~"leader\|router"} == 1` | 5m |
| readsb decoding nothing | warning | `wyse_readsb_messages_last1min == 0 or absent(wyse_readsb_messages_last1min)` | 15m |
| Disk above 80% | warning | `1 - node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"} > 0.8` | 10m |
| Firewall drop surge | info | `rate(wyse_firewall_dropped_packets_total[5m]) > 5` (D-I25). Set the threshold from a week of normal traffic: broadcast and multicast noise on the VLAN is dropped and counted too | 10m |

Not in v1.1 §7, and worth adding:

| Alert | Severity | Expression | For |
|---|---|---|---|
| Collector stopped | warning | `time() - wyse_collector_last_run_seconds > 120` | 5m |
| Firewall not loaded | critical | `wyse_firewall_loaded == 0` | 2m |
| UPS on battery or unreachable | warning | `wyse_ups_status{status=~"OB\|unreachable"} == 1` | 1m |
| Reboot pending | info | `wyse_reboot_required == 1` | 1d |
| EFI fallback stale | warning | `wyse_efi_fallback_current == 0` | 1h |

Notes on the expressions:

- **Consumer alert covers ser2net only.** Home Assistant's OTBR integration
  polls the REST API, so `otbr_rest` is often 0 even when all is well. Add
  `readsb_beast` once `apps-01` holds a standing connection (phase 12).
- **`wyse_otbr_state` carries the role in a label**, with value 1, so the
  alert matches the series whose label is *not* `leader` or `router`. A
  `sum(...) < 1` form would return nothing when no series matches, and
  never fire.
- In a table cell `\|` stands for `|`. Write a plain `|` in the rule file.

## Testing a change

Run `tests/run.sh unit` (`tests/unit/health-collector.bats` runs the collector
against a fixture tree with stand-in commands and checks every metric) and
`tools/validate-offline.sh` (shellcheck and `systemd-analyze verify`).
`tests/run.sh integration` scrapes the real output through node exporter. On
the Wyse, after reinstalling: `sudo systemctl start wyse-health.service`, then
`curl -s http://"$GW_IP":9100/metrics | grep -E '^(wyse_|node_textfile_scrape_error)'`.
`node_textfile_scrape_error` must be 0.
