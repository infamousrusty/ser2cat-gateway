# Tools image for tests/run.sh. Never installed on the gateway.
#
# Ubuntu 26.04 from the same pinned digest as the OTBR build (otbr/PINNED),
# with the checkers and test tools from the Ubuntu archive. tests/run.sh
# always passes the pinned digest and the pinned archive snapshot; the
# defaults below only keep the file valid on its own.
#
# APT_SNAPSHOT: a snapshot.ubuntu.com timestamp, or "current" for today's
# archive.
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
        bats bats-assert bats-support kcov shellcheck yamllint codespell \
        xorriso jq git curl file binutils xz-utils zstd \
        python3 python3-yaml python3-jsonschema \
        nftables openssh-server chrony udev systemd; \
    apt-get clean; rm -rf /var/lib/apt/lists/*; \
    mkdir -p /run/sshd; \
    dpkg-query -W -f='${Package}=${Version}\n' > /etc/wyse-tools-packages.txt
# The repository is mounted at its host path by a different user ID.
RUN git config --system --add safe.directory '*'
CMD ["/bin/bash"]
