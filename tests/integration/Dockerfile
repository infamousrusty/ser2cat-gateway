# Test image for tests/integration/run.sh. Never installed on the gateway.
#
# Ubuntu 26.04 from the same pinned digest as the OTBR build (otbr/PINNED),
# with systemd as PID 1 and the packages the runbook installs. One image serves
# every role in the test (gateway, simulated ups-01, probing clients).
#
# APT_SNAPSHOT: a snapshot.ubuntu.com timestamp (default: the one in
# otbr/PINNED, passed in by run.sh) or "current" for today's archive.
# run.sh always passes the pinned digest; the default only keeps the file valid on its own.
ARG BASE_IMAGE=ubuntu:26.04
FROM ${BASE_IMAGE}
ARG APT_SNAPSHOT=current
ENV DEBIAN_FRONTEND=noninteractive
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates; \
    snap=""; \
    if [ "${APT_SNAPSHOT}" != "current" ]; then \
        snap="-o APT::Snapshot=${APT_SNAPSHOT}"; \
        apt-get ${snap} update; \
    fi; \
    apt-get ${snap} install -y --no-install-recommends \
        systemd systemd-sysv dbus udev kmod procps iproute2 curl jq \
        nftables ser2net readsb rtl-sdr chrony netplan.io openssh-server \
        nut-client nut-server prometheus-node-exporter \
        netcat-openbsd; \
    apt-get clean; rm -rf /var/lib/apt/lists/*; \
    : 'TEST-ONLY: a container has no console, so a login prompt on tty1'; \
    : 'can only fail, and would show up as a failed unit'; \
    systemctl mask getty@tty1.service console-getty.service; \
    dpkg-query -W -f='${Package}=${Version}\n' > /etc/wyse-it-packages.txt
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
