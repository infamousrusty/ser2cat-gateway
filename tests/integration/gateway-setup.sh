#!/usr/bin/env bash
# Runs INSIDE the test gateway container (tests/integration/run.sh starts it).
# Never run it on the Wyse: the runbook is the only way files reach the device.
#
# It installs the repository's files with the same commands as the runbook,
# step by step, using the test values. The fill and noph helpers are taken
# verbatim from the runbook (step 3.4), so the documented helpers are what is
# tested. Differences from the device are marked TEST-ONLY.
set -euo pipefail

REPO=/root/wyse-radio-gateway
cd "${REPO}"
step() { printf '\n== %s\n' "$*"; }
# A part that cannot run here. With WYSE_REQUIRE_ALL=1 (CI) that is an error.
skip() {
    printf 'SKIP  %s\n' "$*"
    if [ "${WYSE_REQUIRE_ALL:-0}" = "1" ]; then
        echo "STRICT: a skipped step fails a run with WYSE_REQUIRE_ALL=1"
        exit 1
    fi
}

# TEST-ONLY: the container runs as root and has no sudo. The runbook's commands
# call sudo, so give them a pass-through.
sudo() { "$@"; }

# TEST-ONLY: the values file comes from the repository, not from the admin.
install -m 0600 tests/integration/values.env /root/wyse-values.env
# The NUT password is never in a values file. This one belongs to the
# simulated UPS (tests/integration/ups/upsd.users).
IT_NUT_PASSWORD=integrationtestonly

# TEST-ONLY: the image also carries nut-server for the simulated ups-01. The
# gateway never has it (the runbook installs nut-client only), so keep it off.
systemctl mask --now nut-server.service >/dev/null 2>&1 || true
systemctl reset-failed nut-server.service 2>/dev/null || true

step "3.4 helpers, verbatim from docs/runbook.md"
helpers="$(awk '
    /^### 3\.4 /            { insec = 1; next }
    insec && /^##/           { exit }
    insec && /^```bash$/     { block++; inblock = 1; next }
    insec && /^```$/         { inblock = 0; next }
    insec && inblock && block == 2 { print }' docs/runbook.md)"
[ -n "${helpers}" ] || { echo "could not extract the helpers from the runbook"; exit 1; }
grep -q '^fill()' <<<"${helpers}" || { echo "runbook helpers block has no fill()"; exit 1; }
# shellcheck disable=SC1090  # the helpers are read from the runbook on purpose
eval "${helpers}"
# The helpers are defined by the eval above; shellcheck cannot see them.
# shellcheck disable=SC2154  # GW_IP and the other values come from the values file
[ "${GW_IP}" = "192.0.2.5" ]

step "4.5 apt settings"
sudo install -m 0644 config/etc/apt/apt.conf.d/52wyse-gateway /etc/apt/apt.conf.d/
apt-config dump | grep -E 'Automatic-Reboot |Install-Recommends '

step "6.1 netplan (generate only: the container's network belongs to Docker)"
np="$(mktemp -d)"; mkdir -p "${np}/etc/netplan"
install -m 0600 config/etc/netplan/60-wyse.yaml "${np}/etc/netplan/60-wyse.yaml"
fill "${np}/etc/netplan/60-wyse.yaml" LAN_IF
noph "${np}/etc/netplan/60-wyse.yaml"
netplan generate --root-dir "${np}"
find "${np}" -name '*.network' -exec cat {} + | grep -E 'IPv6AcceptRA=(yes|true)'
rm -rf "${np}"

step "6.2 sysctl (network keys only)"
# TEST-ONLY: kernel.* and fs.* keys are global to the host kernel, so a test
# container must not set them. The net.* keys belong to this container.
sudo install -m 0644 config/etc/sysctl.d/60-wyse-gateway.conf /etc/sysctl.d/
grep -E '^net\.' /etc/sysctl.d/60-wyse-gateway.conf >/run/it-net.sysctl
if [ ! -d /proc/sys/net/ipv6 ]; then
    # TEST-ONLY: a host kernel without IPv6 (some CI sandboxes) has no such keys.
    skip "IPv6 sysctl keys: this kernel has no IPv6"
    sed -i '/^net\.ipv6\./d' /run/it-net.sysctl
fi
sysctl -q -p /run/it-net.sysctl
[ "$(sysctl -n net.ipv4.ip_forward)" = "0" ]
[ ! -d /proc/sys/net/ipv6 ] || [ "$(sysctl -n net.ipv6.conf.all.forwarding)" = "1" ]

step "6.3 kernel modules (configuration only)"
sudo install -m 0644 config/etc/modprobe.d/wyse-gateway.conf /etc/modprobe.d/
modprobe -c | grep -E '^install (btusb|dvb_usb_rtl28xxu|usb_storage) /bin/false'

step "7 time (parse only: a container does not set the clock)"
ch="$(mktemp)"; install -m 0644 config/etc/chrony/chrony.conf "${ch}"
fill "${ch}" UPS01_IP; noph "${ch}"
chronyd -p -f "${ch}" >/dev/null && echo "config parses"
rm -f "${ch}"

step "8 SSH"
id "${ADMIN_USER}" >/dev/null 2>&1 || useradd -m -s /bin/bash "${ADMIN_USER}"   # TEST-ONLY: the installer makes this user
sudo mkdir -p /root/sshd-installer
sudo find /etc/ssh/sshd_config.d -maxdepth 1 -name '*.conf' ! -name '10-wyse-gateway.conf' \
  -exec mv -v {} /root/sshd-installer/ \;
sudo install -m 0644 config/etc/ssh/sshd_config.d/10-wyse-gateway.conf /etc/ssh/sshd_config.d/
fill /etc/ssh/sshd_config.d/10-wyse-gateway.conf GW_IP ADMIN_USER
noph /etc/ssh/sshd_config.d/10-wyse-gateway.conf
ssh-keygen -A >/dev/null
install -d -m 0755 /run/sshd
sudo sshd -t && echo "sshd config OK"
sudo systemctl daemon-reload
sudo systemctl restart ssh.socket

step "9 firewall"
sudo install -m 0755 config/etc/nftables.conf /etc/nftables.conf
fill /etc/nftables.conf LAN_IF MGMT_NET UPS01_IP HAOS_IP HAOS_MAC MESH_CLIENT_IP APPS01_IP MON01_IP
noph /etc/nftables.conf
sudo nft -c -f /etc/nftables.conf && echo "ruleset OK"
sudo install -D -m 0644 config/etc/systemd/system/nftables.service.d/10-wyse-gw.conf \
  /etc/systemd/system/nftables.service.d/10-wyse-gw.conf
sudo systemctl daemon-reload
sudo systemctl enable --now nftables

step "10 journal"
sudo install -D -m 0644 config/etc/systemd/journald.conf.d/90-wyse.conf /etc/systemd/journald.conf.d/90-wyse.conf
systemd-analyze cat-config systemd/journald.conf | grep -q 'SystemMaxUse=200M'

step "11 UPS: NUT secondary"
sudo install -m 0640 -o root -g nut config/etc/nut/nut.conf /etc/nut/nut.conf
sudo install -m 0640 -o root -g nut config/etc/nut/upsmon.conf /etc/nut/upsmon.conf
fill /etc/nut/upsmon.conf UPS01_IP
# TEST-ONLY: on the device the password is pasted into an editor (never on a
# command line). Here it is the simulated UPS's test password.
sed -i "/^MONITOR /s/\\bNUT_PASSWORD\\b/${IT_NUT_PASSWORD}/" /etc/nut/upsmon.conf
noph /etc/nut/upsmon.conf
sudo install -D -m 0644 config/etc/systemd/system/nut-monitor.service.d/20-hardening.conf \
  /etc/systemd/system/nut-monitor.service.d/20-hardening.conf
sudo systemctl daemon-reload
sudo systemd-analyze verify nut-monitor.service
# TEST-ONLY: the package started upsmon at boot with its empty default
# configuration, and it failed five times within a second. This script reaches
# this line inside systemd's 10-second start limit; an admin typing the
# password (step 11) does not. Clear the limit so the start below is a real one.
systemctl reset-failed nut-monitor 2>/dev/null || true
sudo systemctl enable --now nut-monitor

step "12 metrics and health collector"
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

step "13.2 udev rules (verify only: no radios here)"
ur="$(mktemp --suffix=.rules)"; install -m 0644 config/etc/udev/rules.d/90-wyse-radios.rules "${ur}"
fill "${ur}" ZIGBEE_VID ZIGBEE_PID ZIGBEE_SERIAL THREAD_VID THREAD_PID THREAD_SERIAL MESH_VID MESH_PID MESH_SERIAL
noph "${ur}"
udevadm verify "${ur}"
rm -f "${ur}"

step "14.1 ser2net"
sudo systemctl disable --now ser2net
sudo install -m 0644 config/etc/ser2net.yaml /etc/ser2net.yaml
fill /etc/ser2net.yaml GW_IP HAOS_IP MESH_CLIENT_IP ZIGBEE_LINE
noph /etc/ser2net.yaml
sudo install -D -m 0644 config/etc/systemd/system/ser2net.service.d/10-wyse.conf \
  /etc/systemd/system/ser2net.service.d/10-wyse.conf
sudo systemctl daemon-reload
sudo systemd-analyze verify ser2net.service
sudo systemctl enable --now ser2net

step "15.4 readsb"
sudo systemctl disable --now readsb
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
# TEST-ONLY: there is no SDR in a container, so readsb runs without a
# receiver. Everything else (listeners, JSON output, sandbox) is as installed.
sed -i 's/^RECEIVER_OPTIONS=.*/RECEIVER_OPTIONS="--net-only"/' /etc/default/readsb
sudo systemctl enable --now readsb

step "15.1 and 15.3 otbr-agent (only if the built package was supplied)"
deb="$(find /root -maxdepth 1 -name 'otbr-agent_*_amd64.deb' | head -n1)"
if [ -n "${deb}" ]; then
    want="$(awk '!/^#/ && NF == 2 {print $1}' otbr/SHA256SUMS)"
    [ "$(sha256sum "${deb}" | cut -d' ' -f1)" = "${want}" ] || { echo "otbr-agent package hash mismatch"; exit 1; }
    dpkg -i "${deb}"
    sudo install -m 0644 config/etc/default/otbr-agent /etc/default/otbr-agent
    fill /etc/default/otbr-agent LAN_IF GW_IP RCP_BAUD
    noph /etc/default/otbr-agent
    sudo install -D -m 0644 config/etc/systemd/system/otbr-agent.service.d/10-wyse.conf \
      /etc/systemd/system/otbr-agent.service.d/10-wyse.conf
    sudo install -m 0644 config/etc/systemd/system/otbr-agent.service.d/20-hardening.conf \
      /etc/systemd/system/otbr-agent.service.d/20-hardening.conf
    sudo systemctl daemon-reload
    sudo systemd-analyze verify otbr-agent.service
    otbr-agent --version
    echo "otbr-agent installed (not started: it needs a Thread radio)"
else
    skip "no otbr-agent package in /root"
fi

echo
echo "SETUP OK"
