#!/usr/bin/env bash
# Runs the seed ISO's two late commands against a mock installed system.
# They are the only commands the seed runs, and they run as root in the
# installer, so they are tested here rather than trusted.
#
#   tests/iso/late-commands.sh ISO [--real]
#
# Run it only in a throwaway container (tests/run.sh iso does): it creates
# /target and /run/wyse-seed, as the installer has them, and removes them.
#
# Default mode: blkid, mount and umount are replaced by stand-ins that unpack
# the ISO with xorriso. That tests the commands' logic anywhere.
# --real: the ISO is attached to a loop device and mounted by the kernel, as
# on the Wyse. Needs a privileged container and ISO 9660 support in the
# kernel; where that is missing the real cases print SKIP.
#
# The commands are run with /bin/sh, as the installer runs them.
set -uo pipefail

ISO="${1:?usage: late-commands.sh ISO [--real]}"
MODE="${2:-stub}"
[ "${WYSE_TEST_CONTAINER:-0}" = "1" ] || { echo "refusing: run this through tests/run.sh iso (throwaway container only)"; exit 2; }
[ "$(id -u)" -eq 0 ] || { echo "needs root in the container"; exit 2; }
[ ! -e /target ] || { echo "refusing: /target already exists"; exit 2; }
[ -f "${ISO}" ] || { echo "no such file: ${ISO}"; exit 2; }

fails=0
skips=0
ok()   { printf 'PASS  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'SKIP  %s\n' "$*"; skips=$((skips + 1)); }

W="$(mktemp -d)"
LOG=/target/var/log/wyse-autoinstall.log
LOOP=""
# shellcheck disable=SC2317,SC2329  # called by the EXIT trap
cleanup() {
    mountpoint -q /run/wyse-seed 2>/dev/null && umount /run/wyse-seed
    [ -n "${LOOP}" ] && losetup -d "${LOOP}" 2>/dev/null
    rm -rf "${W}" /target /run/wyse-seed
}
trap cleanup EXIT

# The commands, from the ISO itself
xorriso -osirrox on -indev "${ISO}" -extract /user-data "${W}/user-data" >/dev/null 2>&1 ||
    { echo "cannot read user-data from ${ISO}"; exit 2; }
python3 - "${W}/user-data" "${W}" <<'PY' || { echo "cannot read late-commands"; exit 2; }
import sys, yaml
late = yaml.safe_load(open(sys.argv[1]))["autoinstall"]["late-commands"]
assert len(late) == 2, f"expected 2 late commands, found {len(late)}"
for i, cmd in enumerate(late, 1):
    open(f"{sys.argv[2]}/late{i}.sh", "w").write(cmd)
PY

new_target() { # a fresh mock of the installed system's ESP
    rm -rf /target
    mkdir -p /target/var/log /target/boot/efi/EFI/ubuntu
    echo shim >/target/boot/efi/EFI/ubuntu/shimx64.efi
    echo grub >/target/boot/efi/EFI/ubuntu/grubx64.efi
    echo mm >/target/boot/efi/EFI/ubuntu/mmx64.efi
}
run_late() { # run_late N: as the installer does
    PATH="${STUBS:+${STUBS}:}${PATH}" /bin/sh -c "$(cat "${W}/late$1.sh")"
}
logged() { grep -q -- "$1" "${LOG}" 2>/dev/null; }

echo "== Late command 1: EFI fallback path (open item O1)"
new_target
mkdir -p /target/boot/efi/EFI/BOOT
cp /target/boot/efi/EFI/ubuntu/shimx64.efi /target/boot/efi/EFI/BOOT/BOOTX64.EFI
if run_late 1 && logged '^FALLBACK-OK'; then ok "fallback already the installed shim: reported, nothing changed"
else bad "fallback present and current: expected FALLBACK-OK"; fi
if grep -q '^wyse-radio-gateway seed [0-9]' "${LOG}"; then ok "the log names the seed version and commit"
else bad "no seed version line in the log"; fi

new_target
if run_late 1 && logged '^FALLBACK-COPIED' &&
    cmp -s /target/boot/efi/EFI/BOOT/BOOTX64.EFI /target/boot/efi/EFI/ubuntu/shimx64.efi &&
    cmp -s /target/boot/efi/EFI/BOOT/grubx64.efi /target/boot/efi/EFI/ubuntu/grubx64.efi &&
    cmp -s /target/boot/efi/EFI/BOOT/mmx64.efi /target/boot/efi/EFI/ubuntu/mmx64.efi; then
    ok "fallback missing: the signed shim, GRUB and MokManager are copied"
else bad "fallback missing: expected FALLBACK-COPIED and three files"; fi

new_target
mkdir -p /target/boot/efi/EFI/BOOT
echo "something else" >/target/boot/efi/EFI/BOOT/BOOTX64.EFI
if run_late 1 && logged '^FALLBACK-CHECK' && [ "$(cat /target/boot/efi/EFI/BOOT/BOOTX64.EFI)" = "something else" ]; then
    ok "fallback differs: reported, and left as it is"
else bad "fallback differs: expected FALLBACK-CHECK and an untouched file"; fi

new_target
rm -rf /target/boot/efi
if run_late 1 && logged '^FALLBACK-CHECK'; then ok "no ESP at all: reported, and the command still succeeds"
else bad "no ESP: expected FALLBACK-CHECK and exit status 0"; fi

kit_cases() { # kit_cases LABEL: needs seed_present, seed_absent, seed_tampered
    new_target
    seed_present
    if run_late 2 && logged '^KIT-COPIED'; then ok "$1: kit copied after its checksums verified"
    else bad "$1: expected KIT-COPIED"; sed 's/^/      /' "${LOG}" 2>/dev/null; fi
    R=/target/opt/wyse-radio-gateway
    for f in VERSION config/etc/nftables.conf health/wyse-health-collector docs/runbook.md \
        tools/placeholders.txt otbr/SHA256SUMS SEED-SHA256SUMS; do
        [ -s "${R}/${f}" ] || bad "$1: ${f} is missing from /opt/wyse-radio-gateway"
    done
    if [ ! -e "${R}/wyse-radio-gateway" ]; then ok "$1: the repository is at the top of /opt/wyse-radio-gateway"
    else bad "$1: the archive's top directory was not stripped"; fi
    if [ -z "$(find "${R}" \( ! -user root -o ! -group root -o -perm /022 \) -print -quit)" ]; then
        ok "$1: every file is root's and not writable by others"
    else bad "$1: a file is not root:root or is group/world-writable"; fi
    if xorriso -indev "${ISO}" -find /kit -name '*.deb' 2>/dev/null | grep -q deb; then
        if ls "${R}"/otbr-agent_*.deb >/dev/null 2>&1; then ok "$1: the otbr-agent package is copied too"
        else bad "$1: the package on the seed was not copied"; fi
    fi
    if mountpoint -q /run/wyse-seed; then bad "$1: the seed volume was left mounted"
    else ok "$1: the seed volume is unmounted afterwards"; fi

    new_target
    seed_absent
    if run_late 2 && logged '^KIT-SKIPPED: seed volume not found' && [ ! -e /target/opt ]; then
        ok "$1: no seed volume: skipped, nothing copied, the command still succeeds"
    else bad "$1: no seed volume: expected KIT-SKIPPED and no /target/opt"; fi

    new_target
    seed_tampered
    if run_late 2 && logged '^KIT-SKIPPED: checksum mismatch' && [ ! -e /target/opt ]; then
        ok "$1: a changed kit fails its checksum: skipped, nothing copied"
    else bad "$1: changed kit: expected KIT-SKIPPED and no /target/opt"; sed 's/^/      /' "${LOG}" 2>/dev/null; fi
    seed_absent
}

# A second ISO whose kit no longer matches its SHA256SUMS
mkdir -p "${W}/tampered"
xorriso -osirrox on -indev "${ISO}" -extract / "${W}/tampered" >/dev/null 2>&1
chmod -R u+w "${W}/tampered"
echo "changed after the checksums were written" >>"${W}/tampered/kit/wyse-radio-gateway.tar.gz"
xorriso -as mkisofs -quiet -V CIDATA -J -r -o "${W}/tampered.iso" "${W}/tampered" 2>/dev/null

echo "== Late command 2: copy the repository (stand-in mount)"
STUBS="${W}/stubs"
mkdir -p "${STUBS}"
cat >"${STUBS}/blkid" <<STUB
#!/bin/sh
# stand-in: "blkid -L CIDATA" prints the current seed image, if any
[ -s "${W}/current-seed" ] && [ "\$2" = "CIDATA" ] && cat "${W}/current-seed" && exit 0
exit 2
STUB
cat >"${STUBS}/mount" <<STUB
#!/bin/sh
# stand-in: "mount -o ro DEV DIR" unpacks the ISO into DIR
xorriso -osirrox on -indev "\$3" -extract / "\$4" >/dev/null 2>&1
STUB
cat >"${STUBS}/umount" <<STUB
#!/bin/sh
chmod -R u+w "\$1" && rm -rf "\$1"
STUB
chmod +x "${STUBS}"/*
seed_present()  { echo "${ISO}" >"${W}/current-seed"; }
seed_absent()   { : >"${W}/current-seed"; }
seed_tampered() { echo "${W}/tampered.iso" >"${W}/current-seed"; }
kit_cases "stand-in"
STUBS=""

if [ "${MODE}" = "--real" ]; then
    echo "== Late command 2: copy the repository (kernel mount of a loop device)"
    attach() { # attach FILE: loop device with its node present in this container
        LOOP="$(losetup --find --show --read-only "$1" 2>/dev/null)" || return 1
        [ -b "${LOOP}" ] || mknod "${LOOP}" b 7 "${LOOP#/dev/loop}" 2>/dev/null || return 1
    }
    detach() { [ -n "${LOOP}" ] && losetup -d "${LOOP}" 2>/dev/null; LOOP=""; }
    can_mount=0
    if attach "${ISO}"; then
        mkdir -p "${W}/probe"
        if mount -o ro "${LOOP}" "${W}/probe" 2>/dev/null; then can_mount=1; umount "${W}/probe"; fi
        detach
    fi
    if [ "${can_mount}" -eq 1 ]; then
        seed_present()  { detach; attach "${ISO}"; }
        seed_absent()   { detach; }
        seed_tampered() { detach; attach "${W}/tampered.iso"; }
        seed_present
        found="$(blkid -L CIDATA 2>/dev/null)"
        if [ "${found}" = "${LOOP}" ]; then ok "kernel: blkid finds the seed by its label (${found})"
        else bad "kernel: blkid -L CIDATA gave '${found}', expected ${LOOP}"; fi
        kit_cases "kernel"
    else
        skip "kernel mount: no loop device or no ISO 9660 support here (needs a privileged container on a stock kernel)"
    fi
fi

echo
if [ "${fails}" -eq 0 ]; then
    echo "RESULT: all checks passed$([ "${skips}" -gt 0 ] && echo " (${skips} skipped)")"
else echo "RESULT: ${fails} check(s) failed"; fi
[ "${fails}" -eq 0 ] || exit 1
[ "${skips}" -eq 0 ] || [ "${WYSE_REQUIRE_ALL:-0}" != "1" ] || { echo "STRICT: a skipped check fails this run"; exit 1; }
exit 0
