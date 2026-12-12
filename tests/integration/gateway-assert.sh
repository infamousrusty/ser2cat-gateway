#!/usr/bin/env bash
# Runs INSIDE the test gateway container after gateway-setup.sh.
# Checks what the runbook's acceptance tests check, as far as a container can:
# T2 (listeners), T11 (hardening) and the health metrics. Prints every result
# and exits non-zero if any check failed.
set -uo pipefail

REPO=/root/wyse-radio-gateway
cd "${REPO}" || exit 2
set -a
# shellcheck source=tests/integration/values.env
. tests/integration/values.env
set +a

fails=0
skips=0
ok()  { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'SKIP  %s\n' "$*"; skips=$((skips + 1)); }
check() { # check DESCRIPTION COMMAND...
    local d="$1"; shift
    if "$@" >/dev/null 2>&1; then ok "${d}"; else bad "${d}"; fi
}
is() { # is DESCRIPTION ACTUAL EXPECTED
    if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', expected '$3')"; fi
}

echo "== Services"
for u in nftables ser2net readsb prometheus-node-exporter nut-monitor ssh.socket wyse-health.timer; do
    check "${u} is active" systemctl is-active --quiet "${u}"
done
is "rtl-tcp stays disabled" "$(systemctl is-enabled rtl-tcp 2>/dev/null)" "disabled"
failed="$(systemctl --failed --no-legend --plain | awk '{print $1}' | tr '\n' ' ')"
if [ -z "${failed}" ]; then ok "no failed units"; else bad "failed units: ${failed}"; fi

echo "== T2 listeners (gateway address only)"
# 127.0.0.11 is Docker's own DNS stub inside every container: not the gateway's.
listeners="$(ss -Htln | awk '{print $4}' | grep -v '^127\.0\.0\.11:' | sort)"
for port in 22 4403 6638 9100 30005 30047; do
    if grep -qx "${GW_IP}:${port}" <<<"${listeners}"; then ok "listens on ${GW_IP}:${port}"
    else bad "no listener on ${GW_IP}:${port}"; fi
done
extra="$(grep -vxE "${GW_IP//./\\.}:(22|4403|6638|9100|30005|30047)" <<<"${listeners}" | tr '\n' ' ')"
if [ -z "${extra}" ]; then ok "no other TCP listener"; else bad "unexpected TCP listeners: ${extra}"; fi
udp="$(ss -Hulnp | grep -v '127\.0\.0\.11:' | awk '{print $4}' | tr '\n' ' ')"
if [ -z "${udp}" ]; then ok "no UDP listener (chrony does not run in the container)"; else bad "unexpected UDP listeners: ${udp}"; fi

echo "== Service users and sandbox (T11)"
user_of() { ps -o user= -p "$(systemctl show -p MainPID --value "$1")" 2>/dev/null | tr -d ' '; }
if [ "$(user_of ser2net)" != "root" ] && [ -n "$(user_of ser2net)" ]; then ok "ser2net does not run as root ($(user_of ser2net))"
else bad "ser2net runs as '$(user_of ser2net)'"; fi
is "readsb runs as readsb" "$(user_of readsb)" "readsb"
case "$(user_of prometheus-node-exporter)" in
    prometheus|prometh+) ok "node exporter runs as prometheus" ;;
    *) bad "node exporter runs as '$(user_of prometheus-node-exporter)'" ;;
esac
prop() { systemctl show -p "$2" --value "$1"; }
for u in ser2net readsb prometheus-node-exporter nut-monitor; do
    is "${u}: ProtectSystem=strict" "$(prop "${u}" ProtectSystem)" "strict"
    is "${u}: NoNewPrivileges" "$(prop "${u}" NoNewPrivileges)" "yes"
done
is "ser2net: no capabilities" "$(prop ser2net CapabilityBoundingSet)" ""
is "node exporter: no capabilities" "$(prop prometheus-node-exporter CapabilityBoundingSet)" ""
caps="$(prop nut-monitor CapabilityBoundingSet | tr ' ' '\n' | sort | tr '\n' ' ')"
is "nut-monitor: three capabilities only" "${caps}" "cap_dac_read_search cap_setgid cap_setuid "
# upsmon's network-facing child must not be root
check "upsmon child runs as nut" pgrep -u nut -x upsmon

echo "== otbr-agent comes back after an out-of-memory kill (D-I30)"
if systemctl cat otbr-agent.service >/dev/null 2>&1; then
    is "otbr-agent: Restart=on-failure (upstream's unit)" "$(prop otbr-agent Restart)" "on-failure"
    is "otbr-agent: no signal prevents a restart" "$(prop otbr-agent RestartPreventExitStatus)" ""
    is "otbr-agent: MemoryMax is 256M" "$(prop otbr-agent MemoryMax)" "268435456"
    # The agent cannot run here (no Thread radio), so a stand-in unit with
    # its restart settings shows what systemd does. Its main process is a
    # shell that doubles a string until the kernel kills it at a 32M limit.
    # No child process: the killed process must be the unit's main process,
    # as it would be for the agent. (Not "tail /dev/zero": 26.04's tail
    # copies it out and never grows, so nothing was ever killed.)
    oom_try() { # oom_try UNIT VALUE-OF-RestartPreventExitStatus; sets oom_n and oom_killed
        local failed=0
        oom_n=0
        oom_killed=no
        # The stand-in's own shell expands $a: not this one, and not systemd
        # shellcheck disable=SC2016
        systemd-run -q --unit "$1" --expand-environment=no -p MemoryMax=32M -p MemorySwapMax=0 \
            -p Restart=on-failure -p RestartSec=1 -p "RestartPreventExitStatus=$2" \
            /bin/bash -c 'a=x; while :; do a=$a$a; done' >/dev/null 2>&1
        for _ in $(seq 1 30); do
            oom_n="$(systemctl show -p NRestarts --value "$1" 2>/dev/null)"
            oom_n="${oom_n:-0}"
            [ "${oom_n}" -lt 1 ] || break
            # "failed" three seconds running is final. A unit that is going
            # to be restarted only passes through that state.
            if [ "$(systemctl show -p ActiveState --value "$1")" = "failed" ]; then failed=$((failed + 1)); else failed=0; fi
            [ "${failed}" -lt 3 ] || break
            sleep 1
        done
        journalctl --sync >/dev/null 2>&1 || true
        if journalctl -b -u "$1" --no-pager 2>/dev/null |
            grep -qE "killed by the OOM killer|result 'oom-kill'|status=9/KILL"; then oom_killed=yes; fi
        systemctl stop "$1" >/dev/null 2>&1
        systemctl reset-failed "$1" >/dev/null 2>&1
    }
    if grep -qw memory /sys/fs/cgroup/cgroup.controllers 2>/dev/null; then
        oom_try it-oom-upstream SIGKILL
        is "control: the kernel kills the stand-in at its memory limit" "${oom_killed}" "yes"
        is "control: with upstream's RestartPreventExitStatus=SIGKILL, that kill is final" "${oom_n}" "0"
        oom_try it-oom-wyse "$(prop otbr-agent RestartPreventExitStatus)"
        is "with otbr-agent's settings: the kernel kills the stand-in at its memory limit" "${oom_killed}" "yes"
        if [ "${oom_n}" -ge 1 ]; then ok "with otbr-agent's settings: systemd starts the stand-in again"
        else bad "with otbr-agent's settings: the stand-in was not started again"; fi
    else
        skip "out-of-memory restart: this host gives the container no memory controller"
    fi
else
    skip "otbr-agent.service is not installed here"
fi

echo "== Unit files: systemd ignores nothing in them"
# systemd only warns about a setting it does not know or cannot parse, and
# then ignores it. For a sandbox setting that means it silently does not
# apply, and "systemd-analyze verify" still exits 0. So read its warnings.
for u in ser2net readsb rtl-tcp prometheus-node-exporter nut-monitor otbr-agent wyse-health.service wyse-health.timer; do
    if ! systemctl cat "${u}" >/dev/null 2>&1; then skip "${u} is not installed here"; continue; fi
    ignored="$(systemd-analyze verify --man=no "${u}" 2>&1 |
        grep -E '^/(etc|usr/local)/.*(Unknown (key|section)|Failed to parse|ignoring)' || true)"
    if [ -z "${ignored}" ]; then ok "${u}: every setting in the repository's unit files is accepted"
    else bad "${u}: systemd ignores a setting: ${ignored}"; fi
done

echo "== Exposure (systemd-analyze security; limits in tests/integration/exposure-limits.txt)"
while read -r unit limit; do
    case "${unit}" in ''|\#*) continue ;; esac
    if ! systemctl cat "${unit}" >/dev/null 2>&1; then skip "${unit} is not installed here"; continue; fi
    score="$(systemd-analyze security --no-pager "${unit}" 2>/dev/null \
        | grep -oE 'Overall exposure level[^:]*: [0-9.]+' | awk '{print $NF}')"
    if [ -n "${score}" ] && awk -v s="${score}" -v l="${limit}" 'BEGIN { exit !(s <= l) }'; then
        ok "${unit}: exposure ${score} (limit ${limit})"
    else bad "${unit}: exposure '${score}' is over the limit ${limit}"; fi
done <tests/integration/exposure-limits.txt

echo "== Runbook T11: its overview command lists each sandboxed unit with a score"
# The command is taken from docs/runbook.md, so the test runs what the
# checklist tells the owner to run.
t11="$(grep -m 1 '^systemd-analyze security --no-pager | grep ' docs/runbook.md || true)"
if [ -z "${t11}" ]; then
    bad "the T11 overview command is not in docs/runbook.md"
else
    overview="$(bash -c "${t11}" 2>/dev/null || true)"
    for unit in ser2net readsb prometheus-node-exporter nut-monitor otbr-agent; do
        # The overview lists loaded units only. otbr-agent is installed here
        # but cannot run without a Thread radio; its score is checked by name
        # above, and on the Wyse it is running when T11 is done.
        if ! systemctl is-active --quiet "${unit}.service"; then
            echo "NOTE  T11 overview: ${unit}.service is not running here, so the overview omits it"
            continue
        fi
        limit="$(awk -v u="${unit}.service" '$1 == u {print $2}' tests/integration/exposure-limits.txt)"
        score="$(awk -v u="${unit}.service" '$1 == u {print $2}' <<<"${overview}")"
        if [[ "${score}" =~ ^[0-9]+(\.[0-9]+)?$ ]] && awk -v s="${score}" -v l="${limit}" 'BEGIN { exit !(s <= l) }'; then
            ok "T11 overview: ${unit}.service ${score} (the runbook's limit is ${limit})"
        else bad "T11 overview: no usable line for ${unit}.service (score '${score}', limit ${limit})"; fi
    done
fi

echo "== SSH policy (effective, from sshd -T)"
sshd_t="$(sshd -T 2>/dev/null)"
for want in "listenaddress ${GW_IP}:22" "permitrootlogin no" "passwordauthentication no" \
            "kbdinteractiveauthentication no" "authenticationmethods publickey" \
            "allowusers ${ADMIN_USER}" "allowtcpforwarding no" "x11forwarding no"; do
    if grep -qix "${want}" <<<"${sshd_t}"; then ok "sshd: ${want}"; else bad "sshd: expected '${want}'"; fi
done
only="$(find /etc/ssh/sshd_config.d -maxdepth 1 -name '*.conf' -printf '%f ')"
is "only the repository's sshd drop-in is present" "${only}" "10-wyse-gateway.conf "

echo "== Firewall table"
# "table ip nat" is Docker's own DNS redirect inside every container on a
# user-defined network. It is not the gateway's and the Wyse has no such table.
tables="$(nft list tables | grep -vx 'table ip nat' | tr '\n' ' ')"
is "only table inet gw is loaded" "${tables}" "table inet gw "
check "stopping nftables removes only inet gw, starting restores it" bash -c '
    systemctl stop nftables && ! nft list table inet gw >/dev/null 2>&1 &&
    systemctl start nftables && nft list table inet gw >/dev/null'

echo "== Health metrics through node exporter"
# readsb publishes its one-minute statistics only after its first full minute,
# so run the collector until they appear (90 s at most).
for _ in $(seq 1 18); do
    systemctl start wyse-health.service
    grep -q '^wyse_readsb_messages_last1min ' /var/lib/prometheus/node-exporter/wyse.prom 2>/dev/null && break
    sleep 5
done
sleep 1
metrics="$(curl -fsS --max-time 10 "http://${GW_IP}:9100/metrics")" || bad "node exporter did not answer on ${GW_IP}:9100"
want_metric() {
    if grep -qxF "$1" <<<"${metrics}"; then ok "metric: $1"; else bad "metric missing: $1"; fi
}
want_metric 'node_textfile_scrape_error 0'
want_metric 'wyse_listener_up{port="6638",service="zigbee"} 1'
want_metric 'wyse_listener_up{port="4403",service="meshtastic"} 1'
want_metric 'wyse_listener_up{port="30005",service="readsb_beast"} 1'
want_metric 'wyse_listener_up{port="30047",service="readsb_json"} 1'
want_metric 'wyse_listener_up{port="9100",service="node_exporter"} 1'
want_metric 'wyse_listener_up{port="22",service="ssh"} 1'
want_metric 'wyse_listener_up{port="8081",service="otbr_rest"} 0'
want_metric 'wyse_radio_present{radio="zigbee"} 0'
want_metric 'wyse_firewall_loaded 1'
want_metric 'wyse_ups_status{status="OL"} 1'
want_metric 'wyse_otbr_state{state="unavailable"} 1'
want_metric 'wyse_reboot_required 0'
if grep -q '^wyse_firewall_dropped_packets_total{chain="input"} [0-9]' <<<"${metrics}"; then ok "metric: input drop counter present"
else bad "metric missing: wyse_firewall_dropped_packets_total{chain=\"input\"}"; fi
if grep -q '^wyse_readsb_messages_last1min [0-9]' <<<"${metrics}"; then ok "metric: readsb statistics present"
else bad "metric missing: wyse_readsb_messages_last1min"; fi
check "readsb writes JSON to /run/readsb" test -s /run/readsb/stats.json
is "the collector's file is world-readable" "$(stat -c %a /var/lib/prometheus/node-exporter/wyse.prom 2>/dev/null)" "644"

echo "== NUT"
is "upsmon.conf is 0640 root:nut" "$(stat -c '%a %U %G' /etc/nut/upsmon.conf 2>/dev/null)" "640 root nut"
is "upsc reaches the simulated ups-01" "$(upsc "ups@${UPS01_IP}" ups.status 2>/dev/null)" "OL"
if journalctl -u nut-monitor --no-pager 2>/dev/null | grep -qiE 'unavailable|Login on UPS .* failed|access denied'; then
    bad "nut-monitor logged a login or connection error"
else ok "nut-monitor logged no login error"; fi

echo
# WYSE_REQUIRE_ALL=1 (CI): a skipped check is a failure
if [ "${skips}" -gt 0 ] && [ "${WYSE_REQUIRE_ALL:-0}" = "1" ]; then
    echo "STRICT: ${skips} check(s) skipped, which fails a run with WYSE_REQUIRE_ALL=1"
    fails=$((fails + skips))
fi
if [ "${fails}" -eq 0 ]; then echo "ASSERT OK (${skips} skipped)"; else echo "ASSERT FAILED: ${fails}"; fi
exit $(( fails > 0 ))
