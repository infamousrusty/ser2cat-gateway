#!/usr/bin/env bash
# install-tools.sh: fetch the pinned tools in tools/ci/tools.lock.
# Workstation and CI only. Never runs on the Wyse.
#
#   tools/ci/install-tools.sh [NAME...]     (default: every tool in the lock)
#
# Each archive is downloaded over HTTPS, its SHA-256 is compared with the
# lock, and only then is the one named file unpacked into
# .cache/ci-tools/bin (or $WYSE_CI_TOOLS_DIR). A tool already there with the
# right version marker is kept. x86-64 Linux only.
#
# Set WYSE_CI_TOOLS_OFFLINE=1 to forbid downloads: a missing tool is then an
# error instead of a fetch.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# WYSE_CI_TOOLS_LOCK is for the unit tests only.
LOCK="${WYSE_CI_TOOLS_LOCK:-${ROOT}/tools/ci/tools.lock}"
DEST="${WYSE_CI_TOOLS_DIR:-${ROOT}/.cache/ci-tools}"
die() { printf 'install-tools: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)-$(uname -m)" = "Linux-x86_64" ] || die "the lock holds x86-64 Linux builds only"
for tool in curl sha256sum tar; do
    command -v "${tool}" >/dev/null 2>&1 || die "${tool} is not installed"
done
mkdir -p "${DEST}/bin"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

want=("$@")
found=0
while read -r name version sha member url; do
    case "${name}" in '' | \#*) continue ;; esac
    if [ "${#want[@]}" -gt 0 ]; then
        case " ${want[*]} " in *" ${name} "*) ;; *) continue ;; esac
    fi
    found=$((found + 1))
    [[ "${sha}" =~ ^[0-9a-f]{64}$ && "${url}" == https://* ]] || die "bad lock line for ${name}"
    marker="${DEST}/bin/.${name}.version"
    if [ -x "${DEST}/bin/${name}" ] && [ "$(cat "${marker}" 2>/dev/null)" = "${version} ${sha}" ]; then
        echo "kept      ${name} ${version}"
        continue
    fi
    [ "${WYSE_CI_TOOLS_OFFLINE:-0}" != "1" ] || die "${name} ${version} is not installed and downloads are off"
    archive="${TMP}/${name}.tar.gz"
    curl -fsSL --proto '=https' --tlsv1.2 --retry 3 --max-time 300 -o "${archive}" "${url}" ||
        die "download failed: ${url}"
    have="$(sha256sum "${archive}" | cut -d' ' -f1)"
    [ "${have}" = "${sha}" ] || die "${name}: SHA-256 ${have} is not the locked ${sha}; not installed"
    mkdir "${TMP}/${name}"
    tar -xzf "${archive}" -C "${TMP}/${name}" --no-same-owner "${member}" ||
        die "${name}: ${member} is not in the archive"
    install -m 0755 "${TMP}/${name}/${member}" "${DEST}/bin/${name}"
    printf '%s %s\n' "${version}" "${sha}" >"${marker}"
    echo "installed ${name} ${version}"
done <"${LOCK}"

[ "${found}" -gt 0 ] || die "nothing in the lock matches: ${want[*]:-}"
[ "${#want[@]}" -eq 0 ] || [ "${found}" -eq "${#want[@]}" ] || die "a requested tool is not in the lock: ${want[*]}"
echo "tools are in ${DEST}/bin"
