#!/usr/bin/env bash
# otbr-sbom.sh: write the software bill of materials (SBOM) for the otbr-agent
# package this repository builds. Workstation and CI only.
#
#   tools/sbom/otbr-sbom.sh [--deb FILE] [--build-record FILE] [--out FILE]
#
# Output: CycloneDX 1.6 JSON (default: sbom/out/otbr-agent.cdx.json).
#
# A scanner cannot see inside otbr-agent: OpenThread, mbedTLS, cJSON and
# cpp-httplib are compiled into the two binaries, so the .deb lists none of
# them. This script states them from otbr/PINNED, where every commit and
# release number is pinned and checked by the build (otbr/build-in-container.sh).
#
#   --deb FILE           the built package. Its SHA-256 must be the one in
#                        otbr/SHA256SUMS; it is then recorded as verified.
#   --build-record FILE  build-record.txt from the build: adds the toolchain
#                        and checks its commits against otbr/PINNED.
#   --out FILE           where to write the SBOM.
#
# The same inputs give the same file, byte for byte: the time stamp is the
# commit time of this repository (or SOURCE_DATE_EPOCH) and the serial number
# is derived from the contents. Needs: jq, sha256sum, git or SOURCE_DATE_EPOCH.
set -euo pipefail

# WYSE_REPO_ROOT is for the unit tests only: it points the script at a copy of
# the repository.
ROOT="${WYSE_REPO_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
cd "${ROOT}"
die() { printf 'otbr-sbom: %s\n' "$*" >&2; exit 1; }

DEB=""
RECORD=""
OUT="sbom/out/otbr-agent.cdx.json"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --deb) [ "$#" -ge 2 ] || die "--deb needs a file"; DEB="$2"; shift 2 ;;
        --build-record) [ "$#" -ge 2 ] || die "--build-record needs a file"; RECORD="$2"; shift 2 ;;
        --out) [ "$#" -ge 2 ] || die "--out needs a file"; OUT="$2"; shift 2 ;;
        -h | --help) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
        *) die "unknown argument: $1 (see --help)" ;;
    esac
done
for tool in jq sha256sum; do
    command -v "${tool}" >/dev/null 2>&1 || die "${tool} is not installed"
done

# shellcheck source=otbr/PINNED
. otbr/PINNED
for v in OTBR_TAG OTBR_COMMIT OPENTHREAD_COMMIT CJSON_COMMIT CPPHTTPLIB_COMMIT MBEDTLS_COMMIT \
    MBEDTLS_FRAMEWORK_COMMIT MBEDTLS_VERSION CJSON_VERSION CPPHTTPLIB_VERSION PKG_VERSION BASE_IMAGE APT_SNAPSHOT; do
    [ -n "${!v:-}" ] || die "${v} is not set in otbr/PINNED"
done
for v in OTBR_COMMIT OPENTHREAD_COMMIT CJSON_COMMIT CPPHTTPLIB_COMMIT MBEDTLS_COMMIT MBEDTLS_FRAMEWORK_COMMIT; do
    [[ "${!v}" =~ ^[0-9a-f]{40}$ ]] || die "${v} in otbr/PINNED is not a full commit ID"
done

VERSION="$(cat VERSION)"
DEB_NAME="otbr-agent_${PKG_VERSION}_amd64.deb"
DEB_SHA="$(awk -v n="${DEB_NAME}" '$2 == n {print $1}' otbr/SHA256SUMS)"
[[ "${DEB_SHA}" =~ ^[0-9a-f]{64}$ ]] || die "${DEB_NAME} has no SHA-256 in otbr/SHA256SUMS"

verified=false
if [ -n "${DEB}" ]; then
    [ -f "${DEB}" ] || die "no such file: ${DEB}"
    have="$(sha256sum "${DEB}" | cut -d' ' -f1)"
    [ "${have}" = "${DEB_SHA}" ] || die "${DEB}: SHA-256 ${have} is not the recorded ${DEB_SHA}"
    verified=true
fi

toolchain=""
depends=""
if [ -n "${RECORD}" ]; then
    [ -f "${RECORD}" ] || die "no such file: ${RECORD}"
    rec() { sed -n "s/^$1=//p" "${RECORD}" | head -n 1; }
    [ "$(rec otbr_commit)" = "${OTBR_COMMIT}" ] || die "build record is for another ot-br-posix commit"
    [ "$(rec openthread_commit)" = "${OPENTHREAD_COMMIT}" ] || die "build record is for another OpenThread commit"
    [ "$(rec mbedtls_commit)" = "${MBEDTLS_COMMIT}" ] || die "build record is for another mbedTLS commit"
    [ "$(rec apt_snapshot)" = "${APT_SNAPSHOT}" ] || die "build record used another archive snapshot"
    [ "$(rec sha256)" = "${DEB_SHA}" ] || die "build record's SHA-256 is not the recorded one"
    toolchain="$(rec toolchain | sed 's/[[:space:]]*$//')"
    depends="$(rec depends)"
fi

if [ -z "${SOURCE_DATE_EPOCH:-}" ]; then
    SOURCE_DATE_EPOCH="$(git log -1 --format=%ct HEAD 2>/dev/null)" || die "not a Git checkout: set SOURCE_DATE_EPOCH"
fi
[[ "${SOURCE_DATE_EPOCH}" =~ ^[0-9]+$ ]] || die "SOURCE_DATE_EPOCH is not a number"
STAMP="$(date -u -d "@${SOURCE_DATE_EPOCH}" +%Y-%m-%dT%H:%M:%SZ)"

mkdir -p "$(dirname "${OUT}")"
TMP="$(mktemp)"
trap 'rm -f "${TMP}"' EXIT

jq -n --sort-keys \
    --arg stamp "${STAMP}" --arg repo_version "${VERSION}" \
    --arg pkg_version "${PKG_VERSION}" --arg deb_name "${DEB_NAME}" --arg deb_sha "${DEB_SHA}" \
    --argjson verified "${verified}" \
    --arg otbr_tag "${OTBR_TAG}" --arg otbr "${OTBR_COMMIT}" --arg ot "${OPENTHREAD_COMMIT}" \
    --arg cjson "${CJSON_COMMIT}" --arg cjson_v "${CJSON_VERSION}" \
    --arg httplib "${CPPHTTPLIB_COMMIT}" --arg httplib_v "${CPPHTTPLIB_VERSION}" \
    --arg mbed "${MBEDTLS_COMMIT}" --arg mbed_v "${MBEDTLS_VERSION}" --arg mbedfw "${MBEDTLS_FRAMEWORK_COMMIT}" \
    --arg base_image "${BASE_IMAGE}" --arg snapshot "${APT_SNAPSHOT}" \
    --arg toolchain "${toolchain}" --arg depends "${depends}" \
    -f tools/sbom/otbr-sbom.jq >"${TMP}"

# A stable serial number: a UUID made from the contents
h="$(sha256sum "${TMP}" | cut -c1-32)"
serial="urn:uuid:${h:0:8}-${h:8:4}-5${h:13:3}-8${h:17:3}-${h:20:12}"
jq --sort-keys --arg serial "${serial}" '. + {serialNumber: $serial}' "${TMP}" >"${OUT}"
echo "wrote ${OUT} ($(jq '.components | length' "${OUT}") components, package SHA-256 $([ "${verified}" = true ] && echo 'checked against the file' || echo 'from otbr/SHA256SUMS, file not given'))"
