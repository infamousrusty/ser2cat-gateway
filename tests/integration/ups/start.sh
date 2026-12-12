#!/usr/bin/env bash
# Runs inside the simulated ups-01 container: dummy UPS driver, upsd and a
# primary upsmon, all in the foreground container (no systemd here).
set -euo pipefail
install -d -m 0755 /etc/nut /run/nut
install -m 0644 /it/ups/ups.conf /it/ups/ups.dev /it/ups/upsd.conf /etc/nut/
install -m 0600 /it/ups/upsd.users /it/ups/upsmon.conf /etc/nut/
echo 'MODE=netserver' >/etc/nut/nut.conf
upsdrvctl -u root start
upsd -u root
upsmon -u root
echo "simulated ups-01 ready"
exec sleep infinity
