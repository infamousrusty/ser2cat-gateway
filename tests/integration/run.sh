#!/usr/bin/env bash
# Integration test: the gateway's services, sandboxes, firewall and UPS
# shutdown, in containers. Runs on a CI runner or a disposable VM with Docker.
# It never touches the Wyse.
#
#   tests/integration/run.sh [--keep]
#
# What it does:
#   1. Builds a test image: Ubuntu 26.04 (digest from otbr/PINNED), systemd,
#      and the packages the runbook installs.
#   2. Starts a private Docker network with a gateway container (systemd as
#      PID 1) and a simulated ups-01 (NUT dummy driver).
#   3. Installs this repository's files in the gateway with the runbook's own
#      commands and helpers (gateway-setup.sh), then checks listeners,
#      sandboxes, SSH policy and metrics (gateway-assert.sh).
#   4. Probes every port from an allowed and a disallowed address, and checks
#      that drop logging is rate-limited while the drop counter is not.
#   5. Forces a UPS shutdown on the simulated ups-01 (test T14) and expects
#      the gateway container to power off.
#
# The gateway container is privileged (systemd, nftables). The script changes
# nothing on the host except Docker objects named wyse-it-*, and it removes
# them on exit unless --keep is given.
#
# Environment:
#   APT_SNAPSHOT        snapshot.ubuntu.com timestamp, or "current".
#                       Default: APT_SNAPSHOT from otbr/PINNED.
#   OTBR_DEB            path to a built otbr-agent .deb to install and verify.
#   WYSE_IT_CGROUP2_DIR on a cgroup v1 host only: a mounted cgroup2 directory
#                       to give the gateway container (systemd 259 needs v2).
#   WYSE_IT_KERNEL_LOG  1 = also count kernel log lines for the rate-limit
#                       check. Needs net.netfilter.nf_log_all_netns=1 on the
#                       host: set it first, or run as root and the script
#                       sets it and puts the old value back.
#   WYSE_IT_BUILD_ARGS  extra arguments for "docker build".
#   WYSE_REQUIRE_ALL    1 = a check that would be skipped fails instead (CI).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "${ROOT}"
KEEP=0
[ "${1:-}" = "--keep" ] && KEEP=1

want_snapshot="${APT_SNAPSHOT:-}"
# shellcheck source=otbr/PINNED
. otbr/PINNED
SNAP="${want_snapshot:-${APT_SNAPSHOT}}"
IMG=wyse-it:latest
NET=wyse-it-lan
SUBNET=192.0.2.0/24
GW=192.0.2.5
fails=0
skips=0
ok()   { printf 'PASS  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'SKIP  %s\n' "$*"; skips=$((skips + 1)); }
step() { printf '\n==== %s\n' "$*"; }

nf_log_prev=""
# shellcheck disable=SC2317,SC2329  # called by the EXIT trap
cleanup() {
    if [ -n "${nf_log_prev}" ]; then sysctl -q -w "net.netfilter.nf_log_all_netns=${nf_log_prev}" 2>/dev/null || true; fi
    if [ "${KEEP}" -eq 1 ]; then echo "(--keep: containers and network left in place)"; return; fi
    docker rm -f wyse-it-gw wyse-it-ups >/dev/null 2>&1 || true
    docker network rm "${NET}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

step "1. Build the test image (base ${BASE_IMAGE##*@}, packages from ${SNAP})"
# shellcheck disable=SC2086  # WYSE_IT_BUILD_ARGS is a list of arguments on purpose
docker build ${WYSE_IT_BUILD_ARGS:-} --build-arg "BASE_IMAGE=${BASE_IMAGE}" \
    --build-arg "APT_SNAPSHOT=${SNAP}" -t "${IMG}" tests/integration

step "2. Network, simulated ups-01, gateway"
docker rm -f wyse-it-gw wyse-it-ups >/dev/null 2>&1 || true
docker network rm "${NET}" >/dev/null 2>&1 || true
docker network create --subnet "${SUBNET}" "${NET}" >/dev/null

docker run -d --name wyse-it-ups --hostname ups-01 --network "${NET}" --ip 192.0.2.105 \
    -v "${ROOT}/tests/integration:/it:ro" "${IMG}" bash /it/ups/start.sh >/dev/null

cg=(--cgroupns=private)
if [ "$(stat -fc %T /sys/fs/cgroup)" != "cgroup2fs" ]; then
    [ -n "${WYSE_IT_CGROUP2_DIR:-}" ] || { echo "cgroup v1 host: set WYSE_IT_CGROUP2_DIR to a mounted cgroup2 directory"; exit 2; }
    cg=(--cgroupns=host -v "${WYSE_IT_CGROUP2_DIR}:/sys/fs/cgroup:rw")
fi
docker run -d --name wyse-it-gw --hostname wyse-usb-gw-01 --privileged "${cg[@]}" \
    --network "${NET}" --ip "${GW}" --tmpfs /run --tmpfs /run/lock --tmpfs /tmp "${IMG}" >/dev/null

# The repository goes in as the committed tree would: tracked files only.
docker exec wyse-it-gw mkdir -p /root/wyse-radio-gateway
if git -C "${ROOT}" rev-parse --git-dir >/dev/null 2>&1; then
    git -C "${ROOT}" ls-files -z --cached --others --exclude-standard \
        | tar -C "${ROOT}" --null -T - -cf - | docker exec -i wyse-it-gw tar -C /root/wyse-radio-gateway -xf -
else
    tar -C "${ROOT}" -cf - . | docker exec -i wyse-it-gw tar -C /root/wyse-radio-gateway -xf -
fi
if [ -n "${OTBR_DEB:-}" ]; then docker cp "${OTBR_DEB}" wyse-it-gw:/root/ >/dev/null; fi

for _ in $(seq 1 30); do
    state="$(docker exec wyse-it-gw systemctl is-system-running 2>/dev/null || true)"
    case "${state}" in running|degraded) break ;; esac
    sleep 1
done
echo "gateway systemd state: ${state:-unknown}"
for _ in $(seq 1 30); do
    docker logs wyse-it-ups 2>&1 | grep -q 'simulated ups-01 ready' && break
    sleep 1
done
docker logs wyse-it-ups 2>&1 | grep -q 'simulated ups-01 ready' || { docker logs wyse-it-ups; echo "simulated ups-01 did not start"; exit 1; }

step "3. Install with the runbook's commands, then assert"
docker exec -e "WYSE_REQUIRE_ALL=${WYSE_REQUIRE_ALL:-0}" wyse-it-gw \
    bash /root/wyse-radio-gateway/tests/integration/gateway-setup.sh
sleep 8   # upsmon polls every 5 s; readsb writes its first statistics
if docker exec -e "WYSE_REQUIRE_ALL=${WYSE_REQUIRE_ALL:-0}" wyse-it-gw \
    bash /root/wyse-radio-gateway/tests/integration/gateway-assert.sh; then
    ok "gateway assertions"
else
    bad "gateway assertions (see above)"
    docker exec wyse-it-gw systemctl --failed --no-pager || true
    docker exec wyse-it-gw journalctl -b --no-pager -p warning -n 60 || true
fi

step "4. Firewall probes (T3): each port from each kind of source"
# probe IP PORT... prints "port:open|refused|filtered" for each port.
# open = connected; refused = firewall let it through, nothing listens;
# filtered = no answer within 3 s (dropped).
probe() {
    local ip="$1" mac="$2"; shift 2
    local m=()
    [ -n "${mac}" ] && m=(--mac-address "${mac}")
    docker run --rm --network "${NET}" --ip "${ip}" "${m[@]}" "${IMG}" bash -c '
        gw="$1"; shift
        for p in "$@"; do
            timeout 3 bash -c "exec 3<>/dev/tcp/${gw}/${p}" 2>/dev/null; rc=$?
            case "${rc}" in 0) s=open ;; 124) s=filtered ;; *) s=refused ;; esac
            printf "%s:%s " "${p}" "${s}"
        done' _ "${GW}" "$@"
}
PORTS=(22 6638 4403 8081 30005 30047 9100)
expect() { # expect NAME IP MAC "expected result string"
    local got
    got="$(probe "$2" "$3" "${PORTS[@]}")"
    if [ "${got}" = "$4" ]; then ok "$1 ($2): ${got}"; else bad "$1 ($2): got '${got}' want '$4'"; fi
}
expect "haos"     192.0.2.10 02:42:c0:00:02:0a "22:filtered 6638:open 4403:open 8081:refused 30005:filtered 30047:filtered 9100:filtered "
expect "apps-01"  192.0.2.20 "" "22:filtered 6638:filtered 4403:filtered 8081:filtered 30005:open 30047:open 9100:filtered "
expect "mon-01"   192.0.2.40 "" "22:filtered 6638:filtered 4403:filtered 8081:filtered 30005:filtered 30047:filtered 9100:open "
expect "mgmt"     192.0.2.50 "" "22:open 6638:filtered 4403:filtered 8081:filtered 30005:filtered 30047:filtered 9100:filtered "
expect "stranger" 192.0.2.99 "" "22:filtered 6638:filtered 4403:filtered 8081:filtered 30005:filtered 30047:filtered 9100:filtered "

step "4b. Drops are counted in full and logged at a limited rate (D-I21)"
drops() {
    docker exec wyse-it-gw systemctl start wyse-health.service
    docker exec wyse-it-gw awk -F' ' '/^wyse_firewall_dropped_packets_total\{chain="input"\}/ {print $2}' \
        /var/lib/prometheus/node-exporter/wyse.prom
}
klog=0
NF_LOG=/proc/sys/net/netfilter/nf_log_all_netns
if [ "${WYSE_IT_KERNEL_LOG:-0}" = "1" ] && [ -r "${NF_LOG}" ]; then
    if [ "$(cat "${NF_LOG}")" = "1" ]; then
        klog=1 # already on (CI turns it on first): nothing to set or restore
    elif [ -w "${NF_LOG}" ]; then
        nf_log_prev="$(cat "${NF_LOG}")"
        sysctl -q -w net.netfilter.nf_log_all_netns=1
        klog=1
    fi
fi
before="$(drops)"; before="${before:-0}"
kbefore=0
[ "${klog}" -eq 1 ] && kbefore="$(docker exec wyse-it-gw dmesg | grep -c 'nft-in-drop .*SRC=192.0.2.98 ' || true)"
docker run --rm --network "${NET}" --ip 192.0.2.98 "${IMG}" bash -c '
    for i in $(seq 1 60); do echo x >"/dev/udp/'"${GW}"'/$((20000 + i))"; done; sleep 1' 2>/dev/null
sleep 1
after="$(drops)"; after="${after:-0}"
delta=$(( after - before ))
if [ "${delta}" -ge 55 ]; then ok "drop counter rose by ${delta} for 60 dropped packets"
else bad "drop counter rose by ${delta} for 60 dropped packets (want at least 55)"; fi
if [ "${klog}" -eq 1 ]; then
    kafter="$(docker exec wyse-it-gw dmesg | grep -c 'nft-in-drop .*SRC=192.0.2.98 ' || true)"
    klines=$(( kafter - kbefore ))
    # The earlier probes may already have used the minute's allowance, so the
    # burst itself can log nothing. What must hold: never more than the limit
    # allows, and drop logging works at all (some line since the test began).
    if [ "${klines}" -le 10 ]; then ok "kernel logged ${klines} of 60 drops (limit 5 a minute, burst 5)"
    else bad "kernel logged ${klines} of 60 drops (want at most 10)"; fi
    ktotal="$(docker exec wyse-it-gw dmesg | grep -c "nft-in-drop .*DST=${GW} " || true)"
    if [ "${ktotal}" -ge 1 ]; then ok "drop logging works (${ktotal} lines for the gateway in the kernel log)"
    else bad "no nft-in-drop line for the gateway in the kernel log"; fi
else
    skip "kernel log line count (set WYSE_IT_KERNEL_LOG=1; needs net.netfilter.nf_log_all_netns=1 or root)"
fi

step "5. Forced UPS shutdown (T14): the sandboxed upsmon must power the gateway off"
docker exec wyse-it-gw journalctl -f -u nut-monitor -o cat --no-pager >"${TMPDIR:-/tmp}/wyse-it-upsmon.log" 2>/dev/null &
jpid=$!
sleep 1
docker exec wyse-it-ups upsmon -c fsd
stopped=0
for _ in $(seq 1 90); do
    if [ "$(docker inspect -f '{{.State.Running}}' wyse-it-gw 2>/dev/null)" != "true" ]; then stopped=1; break; fi
    sleep 1
done
kill "${jpid}" 2>/dev/null || true
wait "${jpid}" 2>/dev/null || true
if [ "${stopped}" -eq 1 ]; then ok "the gateway powered off after the forced shutdown"
else bad "the gateway was still running 90 s after the forced shutdown"; fi
if grep -qiE 'forced shutdown in progress|Executing automatic power-fail shutdown' "${TMPDIR:-/tmp}/wyse-it-upsmon.log"; then
    ok "upsmon logged the shutdown"
else bad "upsmon did not log the shutdown"; fi
sed 's/^/   upsmon: /' "${TMPDIR:-/tmp}/wyse-it-upsmon.log" | tail -n 8
rm -f "${TMPDIR:-/tmp}/wyse-it-upsmon.log"

echo
if [ "${skips}" -gt 0 ] && [ "${WYSE_REQUIRE_ALL:-0}" = "1" ]; then
    echo "STRICT: ${skips} check(s) skipped, which fails a run with WYSE_REQUIRE_ALL=1"
    fails=$((fails + skips))
fi
if [ "${fails}" -eq 0 ]; then echo "INTEGRATION RESULT: all checks passed (a SKIP line above names what this host could not test)"
else echo "INTEGRATION RESULT: ${fails} check(s) failed"; fi
exit $(( fails > 0 ))
