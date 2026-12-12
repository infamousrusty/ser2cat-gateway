#!/usr/bin/env bats
# Unit tests for health/wyse-health-collector.
#
# The collector runs against a fixture tree (WYSE_HEALTH_ROOT) with the system
# commands it calls replaced by the stubs in tests/fixtures/stubs. Nothing on
# the machine running the tests is read or changed.

setup() {
    REPO="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
    COLLECTOR="${REPO}/health/wyse-health-collector"
    FIX="${REPO}/tests/fixtures"
    R="${BATS_TEST_TMPDIR}/root"
    export STUB_DATA="${BATS_TEST_TMPDIR}/stub-data"
    mkdir -p "${R}/var/lib/prometheus/node-exporter" "${R}/run" "${R}/dev/radio" \
             "${R}/sys/bus/usb/devices" "${R}/etc/nut" "${R}/snap/bin" "${STUB_DATA}"
    export WYSE_HEALTH_ROOT="${R}"
    OLDPATH="${PATH}"
    export PATH="${FIX}/stubs:${PATH}"
    PROM="${R}/var/lib/prometheus/node-exporter/wyse.prom"
}

teardown() { export PATH="${OLDPATH}"; }

collect() { run "${COLLECTOR}"; }
has()     { grep -qxF -- "$1" "${PROM}" || { echo "missing line: $1"; echo "--- wyse.prom"; cat "${PROM}"; return 1; }; }
hasnt()   { ! grep -qF -- "$1" "${PROM}" || { echo "unexpected: $1"; return 1; }; }
usbdev()  { mkdir -p "${R}/sys/bus/usb/devices/$1"; echo "$2" >"${R}/sys/bus/usb/devices/$1/idVendor"; echo "$3" >"${R}/sys/bus/usb/devices/$1/idProduct"; }

@test "nothing present: every gauge reports the safe default" {
    collect
    [ "${status}" -eq 0 ]
    has 'wyse_radio_present{radio="zigbee"} 0'
    has 'wyse_radio_present{radio="thread"} 0'
    has 'wyse_radio_present{radio="meshtastic"} 0'
    has 'wyse_radio_present{radio="sdr"} 0'
    has 'wyse_listener_up{service="zigbee",port="6638"} 0'
    has 'wyse_consumer_connected{service="zigbee",port="6638"} 0'
    has 'wyse_otbr_state{state="unavailable"} 1'
    has 'wyse_otbr_neighbours 0'
    has 'wyse_reboot_required 0'
    has 'wyse_livepatch_info{supported="unknown",state="unknown"} 1'
    has 'wyse_efi_fallback_current 0'
    has 'wyse_firewall_loaded 0'
    hasnt 'wyse_firewall_dropped_packets_total{'
    hasnt 'wyse_ups_status'
    hasnt 'wyse_readsb_'
}

@test "the output file is complete, world-readable and leaves no temporary file" {
    collect
    [ "${status}" -eq 0 ]
    [ "$(stat -c %a "${PROM}")" = "644" ]
    run find "${R}/var/lib/prometheus/node-exporter" -name '.*'
    [ -z "${output}" ]
    grep -qE '^wyse_collector_last_run_seconds [0-9]{9,}$' "${PROM}"
}

@test "the output is well-formed Prometheus text: HELP and TYPE first, one sample per series" {
    echo 1 >"${R}/run/reboot-required"
    cp "${FIX}/nft-table-inet-gw.json" "${STUB_DATA}/nft-table.json"
    collect
    [ "${status}" -eq 0 ]
    # every sample line: name, optional labels, one number
    run grep -vE '^(# (HELP|TYPE) [a-z_]+ .+|[a-z_]+(\{[a-z_]+="[^"]*"(,[a-z_]+="[^"]*")*\})? -?[0-9]+(\.[0-9]+)?)$' "${PROM}"
    [ -z "${output}" ]
    # no series twice
    run bash -c "grep -v '^#' '${PROM}' | sed 's/ [^ ]*\$//' | sort | uniq -d"
    [ -z "${output}" ]
    # every metric family has a TYPE line before its first sample
    run awk '/^# TYPE /{t[$3]=1; next} /^#/{next} {n=$1; sub(/\{.*/,"",n); if(!(n in t)){print n; bad=1}} END{exit bad}' "${PROM}"
    [ "${status}" -eq 0 ]
}

@test "radios: device links and the SDR's USB IDs are detected" {
    : >"${R}/dev/radio/zigbee"
    : >"${R}/dev/radio/meshtastic"
    usbdev 1-1 1d6b 0002
    usbdev 1-2 0bda 2838
    collect
    has 'wyse_radio_present{radio="zigbee"} 1'
    has 'wyse_radio_present{radio="thread"} 0'
    has 'wyse_radio_present{radio="meshtastic"} 1'
    has 'wyse_radio_present{radio="sdr"} 1'
}

@test "radios: the second RTL-SDR product ID counts, other Realtek devices do not" {
    usbdev 1-3 0bda 2832
    collect
    has 'wyse_radio_present{radio="sdr"} 1'
    rm -rf "${R}/sys/bus/usb/devices/1-3"
    usbdev 1-4 0bda 8153
    mkdir -p "${R}/sys/bus/usb/devices/usb1"      # no ID files: skipped, not an error
    collect
    [ "${status}" -eq 0 ]
    has 'wyse_radio_present{radio="sdr"} 0'
}

@test "listeners: a port is up only if something listens on exactly that port" {
    printf '%s\n' \
        'LISTEN 0 128 192.0.2.5:6638 0.0.0.0:*' \
        'LISTEN 0 128 192.0.2.5:22 0.0.0.0:*' \
        'LISTEN 0 128 192.0.2.5:16638 0.0.0.0:*' >"${STUB_DATA}/ss-listen"
    collect
    has 'wyse_listener_up{service="zigbee",port="6638"} 1'
    has 'wyse_listener_up{service="ssh",port="22"} 1'
    has 'wyse_listener_up{service="meshtastic",port="4403"} 0'
    has 'wyse_listener_up{service="otbr_rest",port="8081"} 0'
    has 'wyse_listener_up{service="node_exporter",port="9100"} 0'
}

@test "consumers: established sessions are counted per port" {
    printf '%s\n' '0 0 192.0.2.5:6638 192.0.2.10:51234' >"${STUB_DATA}/ss-established-6638"
    printf '%s\n' '0 0 192.0.2.5:30005 198.51.100.20:40000' '0 0 192.0.2.5:30005 198.51.100.20:40001' \
        >"${STUB_DATA}/ss-established-30005"
    collect
    has 'wyse_consumer_connected{service="zigbee",port="6638"} 1'
    has 'wyse_consumer_connected{service="readsb_beast",port="30005"} 2'
    has 'wyse_consumer_connected{service="meshtastic",port="4403"} 0'
}

@test "Thread: role and neighbour count come from ot-ctl while the agent is active" {
    : >"${STUB_DATA}/active-otbr-agent"
    printf 'leader\r\nDone\r\n' >"${STUB_DATA}/ot-ctl-state"
    printf '%s\n' '0x4c01 0x9400 Done' >"${STUB_DATA}/ot-ctl-neighbors"
    collect
    has 'wyse_otbr_state{state="leader"} 1'
    has 'wyse_otbr_neighbours 2'
}

@test "Thread: an inactive agent or an unknown role is reported as unavailable" {
    printf 'leader\r\nDone\r\n' >"${STUB_DATA}/ot-ctl-state"
    collect                                     # agent not active: ot-ctl is not asked
    has 'wyse_otbr_state{state="unavailable"} 1'
    : >"${STUB_DATA}/active-otbr-agent"
    printf 'Error 13: InvalidState"} evil 1\r\n' >"${STUB_DATA}/ot-ctl-state"
    collect
    has 'wyse_otbr_state{state="unavailable"} 1'
    hasnt 'evil'
}

@test "readsb: statistics are read from stats.json and stats.prom is copied alongside" {
    mkdir -p "${R}/run/readsb"
    echo '{"last1min":{"messages":1234},"aircraft_with_pos":17}' >"${R}/run/readsb/stats.json"
    echo 'readsb_messages_valid 99' >"${R}/run/readsb/stats.prom"
    collect
    has 'wyse_readsb_messages_last1min 1234'
    has 'wyse_readsb_aircraft_with_pos 17'
    [ "$(cat "${R}/var/lib/prometheus/node-exporter/readsb.prom")" = "readsb_messages_valid 99" ]
    [ "$(stat -c %a "${R}/var/lib/prometheus/node-exporter/readsb.prom")" = "644" ]
}

@test "readsb: a stale copy is removed when readsb stops, and broken JSON adds nothing" {
    mkdir -p "${R}/run/readsb"
    echo 'old 1' >"${R}/var/lib/prometheus/node-exporter/readsb.prom"
    echo '{not json' >"${R}/run/readsb/stats.json"
    collect
    [ "${status}" -eq 0 ]
    [ ! -e "${R}/var/lib/prometheus/node-exporter/readsb.prom" ]
    hasnt 'wyse_readsb_'
}

@test "reboot: /run/reboot-required sets the flag" {
    : >"${R}/run/reboot-required"
    collect
    has 'wyse_reboot_required 1'
}

@test "Livepatch: state comes from the client, is cached, and labels are sanitised" {
    cp "${FIX}/stubs/canonical-livepatch" "${R}/snap/bin/canonical-livepatch"
    echo '{"Status":[{"Supported":"supported","Livepatch":{"State":"applied\"} injected 1"}}]}' >"${STUB_DATA}/livepatch.json"
    collect
    has 'wyse_livepatch_info{supported="supported",state="appliedinjected1"} 1'
    hasnt 'injected 1'
    collect                                      # second run inside the cache time
    [ "$(wc -l <"${STUB_DATA}/livepatch-calls")" -eq 1 ]
    has 'wyse_livepatch_info{supported="supported",state="appliedinjected1"} 1'
}

@test "Livepatch: an expired cache is refreshed" {
    cp "${FIX}/stubs/canonical-livepatch" "${R}/snap/bin/canonical-livepatch"
    echo '{"Status":[{"Supported":"supported","Livepatch":{"State":"nothing-to-apply"}}]}' >"${STUB_DATA}/livepatch.json"
    collect
    touch -d '20 minutes ago' "${R}/run/wyse-health/livepatch.prom"
    echo '{"Status":[{"Supported":"kernel-end-of-life","Livepatch":{"State":"unapplied"}}]}' >"${STUB_DATA}/livepatch.json"
    collect
    [ "$(wc -l <"${STUB_DATA}/livepatch-calls")" -eq 2 ]
    has 'wyse_livepatch_info{supported="kernel-end-of-life",state="unapplied"} 1'
}

@test "EFI fallback: 1 only when BOOTX64.EFI is byte-identical to the installed shim" {
    mkdir -p "${R}/boot/efi/EFI/BOOT" "${R}/boot/efi/EFI/ubuntu"
    echo shim-v1 >"${R}/boot/efi/EFI/ubuntu/shimx64.efi"
    echo shim-v1 >"${R}/boot/efi/EFI/BOOT/BOOTX64.EFI"
    collect
    has 'wyse_efi_fallback_current 1'
    echo shim-v2 >"${R}/boot/efi/EFI/ubuntu/shimx64.efi"
    collect
    has 'wyse_efi_fallback_current 0'
    rm "${R}/boot/efi/EFI/BOOT/BOOTX64.EFI"
    collect
    has 'wyse_efi_fallback_current 0'
}

@test "UPS: each status flag becomes a series, from the UPS named in upsmon.conf" {
    printf '%s\n' '# comment' 'MONITOR ups@203.0.113.105 1 wyse not-a-real-password secondary' >"${R}/etc/nut/upsmon.conf"
    echo 'OB LB' >"${STUB_DATA}/upsc-status"
    collect
    has 'wyse_ups_status{status="OB"} 1'
    has 'wyse_ups_status{status="LB"} 1'
    grep -qxF 'ups@203.0.113.105 ups.status' "${STUB_DATA}/upsc-calls"
    # the password never reaches the metrics file
    hasnt 'not-a-real-password'
}

@test "UPS: no answer is reported as unreachable, and odd flags are sanitised" {
    printf '%s\n' 'MONITOR ups@203.0.113.105 1 wyse x secondary' >"${R}/etc/nut/upsmon.conf"
    collect
    has 'wyse_ups_status{status="unreachable"} 1'
    echo 'OL"}x 1' >"${STUB_DATA}/upsc-status"
    collect
    has 'wyse_ups_status{status="OL"} 1'
    hasnt '"}x'
}

@test "firewall: loaded table gives per-chain drop counters summed over drop rules" {
    cp "${FIX}/nft-table-inet-gw.json" "${STUB_DATA}/nft-table.json"
    collect
    has 'wyse_firewall_loaded 1'
    has 'wyse_firewall_dropped_packets_total{chain="input"} 59'
    has 'wyse_firewall_dropped_packets_total{chain="forward"} 10'     # 7 (IPv4 drop) + 3 (final rule)
    has '# TYPE wyse_firewall_dropped_packets_total counter'
}

@test "firewall: a table without counted drop rules reports loaded and no counters" {
    echo '{"nftables":[{"metainfo":{"json_schema_version":1}},{"table":{"family":"inet","name":"gw","handle":1}}]}' \
        >"${STUB_DATA}/nft-table.json"
    collect
    [ "${status}" -eq 0 ]
    has 'wyse_firewall_loaded 1'
    hasnt 'wyse_firewall_dropped_packets_total{'
}

@test "a missing textfile directory is an error and writes nothing" {
    rm -rf "${R}/var/lib/prometheus/node-exporter"
    collect
    [ "${status}" -ne 0 ]
    [ ! -e "${PROM}" ]
}
