#!/usr/bin/env bash
# build-seed-iso.sh: build the autoinstall seed ISO. Runs on a workstation or
# in CI, never on the Wyse.
#
#   iso/build-seed-iso.sh [--otbr-deb FILE] [--schema FILE] [--out DIR]
#
# The seed is a small ISO 9660 volume labelled CIDATA. The Ubuntu installer
# reads its answers from it (iso/user-data). It also carries a copy of this
# repository for the runbook, and the otbr-agent package if one is given.
# It does not contain Ubuntu: use it next to the stock Ubuntu Server ISO
# named in iso/PINNED (iso/README.md).
#
# Everything on the ISO comes from the committed state (git HEAD), never from
# the working tree, so an untracked or ignored local file (a values file, a
# key) cannot end up on it. For one commit and one otbr-agent package, the ISO
# is the same byte for byte on every build with the same tools.
#
#   --otbr-deb FILE  add the built otbr-agent package. Its SHA-256 must be the
#                    one recorded in otbr/SHA256SUMS, or the build stops.
#   --schema FILE    also check user-data against the installer's JSON schema
#                    (see iso/PINNED). tests/run.sh does this.
#   --out DIR        output directory (default: iso/out).
#
# Output: DIR/wyse-radio-gateway-seed-VERSION.iso and the same name with
# .sha256. Needs: git, xorriso, gzip, python3 with PyYAML.
set -euo pipefail

# WYSE_REPO_ROOT is for the unit tests only: it points the script at a copy of
# the repository.
ROOT="${WYSE_REPO_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "${ROOT}"

# What the runbook uses on the Wyse. Anything not listed stays off the ISO.
KIT_PATHS=(ARCHITECTURE.md CHANGELOG.md README.md VERSION config docs health
    otbr/PINNED otbr/README.md otbr/SHA256SUMS tools/placeholders.txt)

die() { printf 'build-seed-iso: %s\n' "$*" >&2; exit 1; }

OTBR_DEB=""
SCHEMA=""
OUT="iso/out"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --otbr-deb) [ "$#" -ge 2 ] || die "--otbr-deb needs a file"; OTBR_DEB="$2"; shift 2 ;;
        --schema) [ "$#" -ge 2 ] || die "--schema needs a file"; SCHEMA="$2"; shift 2 ;;
        --out) [ "$#" -ge 2 ] || die "--out needs a directory"; OUT="$2"; shift 2 ;;
        -h | --help) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
        *) die "unknown argument: $1 (see --help)" ;;
    esac
done

for tool in git xorriso gzip sha256sum python3; do
    command -v "${tool}" >/dev/null 2>&1 || die "${tool} is not installed"
done
git rev-parse --verify --quiet 'HEAD^{commit}' >/dev/null || die "not a Git checkout with a commit"

COMMIT="$(git rev-parse HEAD)"
VERSION="$(git show HEAD:VERSION 2>/dev/null)" ||
    die "VERSION is not in the commit at HEAD: commit first (the seed is built from the commit, never from the working tree)"
[[ "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "VERSION at HEAD is not MAJOR.MINOR.PATCH: '${VERSION}'"
# One fixed time for every file and for the volume: the commit's time.
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct HEAD)}"
[[ "${SOURCE_DATE_EPOCH}" =~ ^[0-9]+$ ]] || die "SOURCE_DATE_EPOCH is not a number"
export SOURCE_DATE_EPOCH TZ=UTC LC_ALL=C

if [ -n "$(git status --porcelain --untracked-files=no -- iso "${KIT_PATHS[@]}")" ]; then
    echo "build-seed-iso: note: uncommitted changes are NOT on the ISO (it is built from ${COMMIT:0:12})" >&2
fi

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
STAGE="${WORK}/stage"
mkdir -p "${STAGE}/kit"

# Answers file, with the version and commit written in
git show HEAD:iso/user-data | sed -e "s/@VERSION@/${VERSION}/g" -e "s/@COMMIT@/${COMMIT:0:12}/g" >"${STAGE}/user-data"
git show HEAD:iso/meta-data >"${STAGE}/meta-data"
git show HEAD:iso/check-user-data.py >"${WORK}/check-user-data.py"
checker=(python3 "${WORK}/check-user-data.py" "${STAGE}/user-data" --built)
[ -n "${SCHEMA}" ] && checker+=(--schema "${SCHEMA}")
if ! "${checker[@]}" >"${WORK}/check.log"; then
    grep -E '^(FAIL|RESULT)' "${WORK}/check.log" >&2 || cat "${WORK}/check.log" >&2
    die "iso/user-data breaks a rule (see above); nothing built"
fi
echo "user-data: $(grep -c '^PASS' "${WORK}/check.log") rules passed$([ -n "${SCHEMA}" ] && echo ', installer schema included')"

# The repository copy for the runbook
git archive --format=tar --prefix=wyse-radio-gateway/ HEAD -- "${KIT_PATHS[@]}" |
    gzip -n -9 >"${STAGE}/kit/wyse-radio-gateway.tar.gz"

# Optional: the otbr-agent package, only if it is the recorded build
if [ -n "${OTBR_DEB}" ]; then
    [ -f "${OTBR_DEB}" ] || die "no such file: ${OTBR_DEB}"
    deb_name="$(basename "${OTBR_DEB}")"
    want="$(git show HEAD:otbr/SHA256SUMS | awk -v n="${deb_name}" '$2 == n {print $1}')"
    [ -n "${want}" ] || die "${deb_name} is not listed in otbr/SHA256SUMS"
    have="$(sha256sum "${OTBR_DEB}" | cut -d' ' -f1)"
    [ "${have}" = "${want}" ] || die "${deb_name}: SHA-256 ${have} is not the recorded ${want}"
    cp "${OTBR_DEB}" "${STAGE}/kit/${deb_name}"
    echo "otbr-agent: ${deb_name} matches otbr/SHA256SUMS"
fi

(cd "${STAGE}/kit" && sha256sum -- * >"${WORK}/SHA256SUMS" && mv "${WORK}/SHA256SUMS" SHA256SUMS)

cat >"${STAGE}/README.txt" <<TXT
wyse-radio-gateway autoinstall seed ${VERSION}
Built from commit ${COMMIT}

This volume (label CIDATA) answers the Ubuntu Server 26.04 installer's
questions for wyse-usb-gw-01. It holds no password, key or token.
It does not contain Ubuntu. How to use it: docs/runbook.md, step 2, and
iso/README.md in the repository.

user-data   the installer's answers (autoinstall)
meta-data   required by the installer; no settings
kit/        a copy of the repository for the runbook, with SHA256SUMS
TXT

# Fixed times and modes, so the same commit gives the same bytes
find "${STAGE}" -type d -exec chmod 0755 {} +
find "${STAGE}" -type f -exec chmod 0644 {} +
find "${STAGE}" -exec touch -h -d "@${SOURCE_DATE_EPOCH}" {} +

mkdir -p "${OUT}"
ISO="${OUT}/wyse-radio-gateway-seed-${VERSION}.iso"
rm -f "${ISO}" "${ISO}.sha256"
# -V CIDATA: the label the installer looks for. -J -r: Joliet and Rock Ridge
# names, files owned by root and read-only. xorriso takes every other date
# from SOURCE_DATE_EPOCH.
xorriso -as mkisofs -quiet -V CIDATA -J -r -o "${ISO}" "${STAGE}" 2>"${WORK}/xorriso.log" ||
    { cat "${WORK}/xorriso.log" >&2; die "xorriso failed"; }

# Read the ISO back: label and every file must be what was staged
label="$(xorriso -indev "${ISO}" -pvd_info 2>/dev/null | sed -n 's/^Volume Id *: *//p')"
[ "${label}" = "CIDATA" ] || die "volume label is '${label}', not CIDATA"
mkdir "${WORK}/readback"
xorriso -osirrox on -indev "${ISO}" -extract / "${WORK}/readback" >/dev/null 2>&1 || die "cannot read the ISO back"
chmod -R u+w "${WORK}/readback"
diff -r "${STAGE}" "${WORK}/readback" >/dev/null || die "the ISO's contents differ from what was staged"
(cd "${WORK}/readback/kit" && sha256sum --quiet -c SHA256SUMS) || die "kit checksums do not verify on the ISO"

(cd "${OUT}" && sha256sum "$(basename "${ISO}")" >"$(basename "${ISO}").sha256")
echo "built: ${ISO}"
echo "size:  $(stat -c %s "${ISO}") bytes"
echo "sha256: $(cut -d' ' -f1 "${ISO}.sha256")"
