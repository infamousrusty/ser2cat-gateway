#!/usr/bin/env bash
# Builds the otbr-agent .deb for the Wyse radio gateway.
#
# Runs INSIDE a disposable Ubuntu 26.04 amd64 container, never on the Wyse.
# The repository is mounted read-only at /src and the result goes to /out.
# See otbr/README.md for the one podman/docker command that runs this.
#
# It installs build tools into the container, clones ot-br-posix at the pinned
# commit, checks every commit against otbr/PINNED, builds with the gateway's
# options, and packages binaries plus the systemd unit. Nothing under /etc is
# packaged: site configuration lives in config/ and is installed by the runbook.
set -euo pipefail

SRC=/src
OUT=/out
# shellcheck source=otbr/PINNED
. "${SRC}/otbr/PINNED"

fail() { echo "BUILD FAILED: $*" >&2; exit 1; }

# 1. Right base
. /etc/os-release
[ "${VERSION_ID}" = "26.04" ] || fail "base is ${PRETTY_NAME}, need Ubuntu 26.04"
[ "$(dpkg --print-architecture)" = "amd64" ] || fail "need amd64"
[ -d "${OUT}" ] || fail "mount an output directory at ${OUT}"

# 2. Build tools (container only), from the pinned archive snapshot so every
#    build gets the same toolchain. apt fetches signed indexes from
#    snapshot.ubuntu.com for the image's own sources.
#    The snapshot service is HTTPS only and the base image has no CA store,
#    so ca-certificates comes first from the image's normal sources. apt checks
#    the archive signatures either way; the CA store does not reach the .deb.
[ -n "${APT_SNAPSHOT:-}" ] || fail "APT_SNAPSHOT is not set in otbr/PINNED"
export DEBIAN_FRONTEND=noninteractive
if [ ! -s /etc/ssl/certs/ca-certificates.crt ]; then
    apt-get update
    apt-get install -y --no-install-recommends ca-certificates
fi
APT=(apt-get -o "APT::Snapshot=${APT_SNAPSHOT}")
"${APT[@]}" update
"${APT[@]}" install -y --no-install-recommends \
    ca-certificates git build-essential cmake ninja-build pkg-config dpkg-dev python3 \
    libreadline-dev libncurses-dev libjsoncpp-dev libprotobuf-dev protobuf-compiler

# 3. Source at the pinned commits
rm -rf /build && mkdir -p /build
git clone --quiet --depth 1 --branch "${OTBR_TAG}" "${OTBR_REPO}" /build/ot-br-posix
cd /build/ot-br-posix
[ "$(git rev-parse HEAD)" = "${OTBR_COMMIT}" ] || fail "tag ${OTBR_TAG} is not ${OTBR_COMMIT}"
git submodule update --init --depth 1 \
    third_party/openthread/repo third_party/cJSON/repo third_party/cpp-httplib/repo
[ "$(git -C third_party/openthread/repo rev-parse HEAD)" = "${OPENTHREAD_COMMIT}" ] || fail "openthread commit"
[ "$(git -C third_party/cJSON/repo rev-parse HEAD)" = "${CJSON_COMMIT}" ] || fail "cJSON commit"
[ "$(git -C third_party/cpp-httplib/repo rev-parse HEAD)" = "${CPPHTTPLIB_COMMIT}" ] || fail "cpp-httplib commit"
git -C third_party/openthread/repo submodule update --init --depth 1 third_party/mbedtls/repo
[ "$(git -C third_party/openthread/repo/third_party/mbedtls/repo rev-parse HEAD)" = "${MBEDTLS_COMMIT}" ] \
    || fail "mbedtls commit"
git -C third_party/openthread/repo/third_party/mbedtls/repo submodule update --init --depth 1 framework
[ "$(git -C third_party/openthread/repo/third_party/mbedtls/repo/framework rev-parse HEAD)" \
    = "${MBEDTLS_FRAMEWORK_COMMIT}" ] || fail "mbedtls framework commit"
# Release numbers of the bundled libraries, from their own headers (for the SBOM)
hdr() { sed -n "s/^#define $2[[:space:]]\{1,\}\"\{0,1\}\([0-9][0-9.]*\)\"\{0,1\}[[:space:]]*\$/\1/p" "$1"; }
MBED_H=third_party/openthread/repo/third_party/mbedtls/repo/include/mbedtls/build_info.h
CJSON_H=third_party/cJSON/repo/cJSON.h
[ "$(hdr "${MBED_H}" MBEDTLS_VERSION_STRING)" = "${MBEDTLS_VERSION}" ] || fail "mbedTLS is not ${MBEDTLS_VERSION}"
[ "$(hdr "${CJSON_H}" CJSON_VERSION_MAJOR).$(hdr "${CJSON_H}" CJSON_VERSION_MINOR).$(hdr "${CJSON_H}" CJSON_VERSION_PATCH)" \
    = "${CJSON_VERSION}" ] || fail "cJSON is not ${CJSON_VERSION}"
[ "$(hdr third_party/cpp-httplib/repo/httplib.h CPPHTTPLIB_VERSION)" = "${CPPHTTPLIB_VERSION}" ] \
    || fail "cpp-httplib is not ${CPPHTTPLIB_VERSION}"
SOURCE_DATE_EPOCH="$(git log -1 --format=%ct)"
export SOURCE_DATE_EPOCH

# 4. Configure and build. Option names checked against ot-br-posix v2026.12.0
#    (etc/cmake/options.cmake and script/_otbr). See otbr/README.md.
cmake -GNinja -S . -B /build/out \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DBUILD_TESTING=OFF \
    -DOTBR_SYSTEMD_UNIT_DIR=/usr/lib/systemd/system \
    -DOTBR_INFRA_IF_NAME=eth0 \
    -DOTBR_VENDOR_NAME=OpenThread \
    -DOTBR_PRODUCT_NAME=BorderRouter \
    -DOTBR_MDNS=openthread \
    -DOTBR_BORDER_ROUTING=ON \
    -DOTBR_REST=ON \
    -DCPPHTTPLIB_REQUEST_URI_MAX_LENGTH=2048 \
    -DOTBR_WEB=OFF \
    -DOTBR_DBUS=OFF \
    -DOTBR_BACKBONE_ROUTER=OFF \
    -DOTBR_NAT64=OFF \
    -DOTBR_TREL=OFF \
    -DOTBR_DHCP6_PD=OFF \
    -DOT_FIREWALL=OFF \
    -DOTBR_NFTABLES=OFF \
    -DOTBR_VERSION="${OTBR_TAG}" \
    -DOT_PACKAGE_VERSION="${OTBR_TAG}"
ninja -C /build/out
rm -rf /build/stage
DESTDIR=/build/stage ninja -C /build/out install/strip

# 5. Keep only the agent, the CLI and the unit (step 5a adds the licence notices)
PKG=/build/pkg
rm -rf "${PKG}" && mkdir -p "${PKG}/usr/sbin" "${PKG}/usr/lib/systemd/system" "${PKG}/DEBIAN"
install -m 0755 /build/stage/usr/sbin/otbr-agent "${PKG}/usr/sbin/otbr-agent"
install -m 0755 /build/stage/usr/sbin/ot-ctl "${PKG}/usr/sbin/ot-ctl"
install -m 0644 /build/stage/usr/lib/systemd/system/otbr-agent.service \
    "${PKG}/usr/lib/systemd/system/otbr-agent.service"
echo "Staged install contained (only the three files above are packaged):"
(cd /build/stage && find . -type f | sort)

# 5a. Licence notices. Each part built into the two programs keeps its own
#     licence, and each licence asks that its text goes with the binary. The
#     texts are copied unchanged from the pinned sources, so they follow the
#     pins. The list at the top comes from otbr/debian/copyright.in.
OT=third_party/openthread/repo
#     Which bundled parts did the build compile? Any part not named here has
#     no notice in the package, so the build stops until someone adds one.
#     cpp-httplib is a header only and leaves no object file.
for part in $(find /build/out -name '*.o' -path '*/third_party/*' \
                  | sed 's|.*/third_party/\([^/]*\)/.*|\1|' | sort -u); do
    case "${part}" in
        openthread|mbedtls|cJSON|cpp-httplib|tcplp) ;;
        *) fail "bundled part '${part}' was compiled but the package has no licence notice for it" ;;
    esac
done
#     OpenThread always compiles its TCP library (tcplp, BSD code from
#     FreeBSD), but ot-br-posix sets OT_TCP OFF, so none of it is linked.
#     Prove that from the symbols of the unstripped programs.
TCPLP_A="$(find /build/out -name 'libtcplp-ftd.a')"
[ -s "${TCPLP_A}" ] || fail "libtcplp-ftd.a not found: check the licence notices by hand"
nm -g --defined-only "${TCPLP_A}" | awk 'NF == 3 { print $3 }' | sort -u > /build/tcplp.syms
[ -s /build/tcplp.syms ] || fail "no symbols read from ${TCPLP_A}"
for bin in otbr-agent ot-ctl; do
    UNSTRIPPED="$(find /build/out -type f -name "${bin}" -perm -u+x)"
    nm --defined-only "${UNSTRIPPED}" | awk 'NF == 3 { print $3 }' | sort -u > /build/bin.syms
    grep -qx main /build/bin.syms || fail "no symbols read from ${UNSTRIPPED}"
    [ -z "$(comm -12 /build/tcplp.syms /build/bin.syms)" ] \
        || fail "${bin} holds OpenThread's TCP code (tcplp), but the package has no notice for it"
done
DOC="${PKG}/usr/share/doc/otbr-agent"
mkdir -p "${DOC}"
notice() {  # notice <heading> <file>
    [ -s "$2" ] || fail "licence text missing: $2"
    printf '\n\n%s\n%s\n\n' "$1" "$(printf '%s' "$1" | sed 's/./=/g')"
    cat "$2"
}
sed -e "s|@VERSION@|${PKG_VERSION}|" \
    -e "s|@OTBR_TAG@|${OTBR_TAG}|" \
    -e "s|@OTBR_COMMIT@|${OTBR_COMMIT}|" \
    -e "s|@OPENTHREAD_COMMIT@|${OPENTHREAD_COMMIT}|" \
    -e "s|@MBEDTLS_VERSION@|${MBEDTLS_VERSION}|" \
    -e "s|@MBEDTLS_COMMIT@|${MBEDTLS_COMMIT}|" \
    -e "s|@CJSON_VERSION@|${CJSON_VERSION}|" \
    -e "s|@CJSON_COMMIT@|${CJSON_COMMIT}|" \
    -e "s|@CPPHTTPLIB_VERSION@|${CPPHTTPLIB_VERSION}|" \
    -e "s|@CPPHTTPLIB_COMMIT@|${CPPHTTPLIB_COMMIT}|" \
    "${SRC}/otbr/debian/copyright.in" > "${DOC}/copyright"
if grep -q '@[A-Z_]\{1,\}@' "${DOC}/copyright"; then
    fail "a placeholder was left in the copyright file"
fi
{
    notice "ot-br-posix: LICENSE" LICENSE
    notice "ot-br-posix: NOTICE" NOTICE
    notice "OpenThread: LICENSE" "${OT}/LICENSE"
    notice "OpenThread: NOTICE" "${OT}/NOTICE"
    notice "Mbed TLS: LICENSE" "${OT}/third_party/mbedtls/repo/LICENSE"
    notice "cJSON: LICENSE" third_party/cJSON/repo/LICENSE
    notice "cpp-httplib: LICENSE" third_party/cpp-httplib/repo/LICENSE
} >> "${DOC}/copyright"
chmod 0644 "${DOC}/copyright"

# 6. Runtime dependencies from the binaries themselves
mkdir -p "${PKG}/debian"
printf 'Source: otbr-agent\n\nPackage: otbr-agent\nArchitecture: amd64\n' > "${PKG}/debian/control"
SHLIBS="$(cd "${PKG}" && dpkg-shlibdeps -O -e usr/sbin/otbr-agent -e usr/sbin/ot-ctl \
          | sed -n 's/^shlibs:Depends=//p')"
rm -rf "${PKG}/debian"
[ -n "${SHLIBS}" ] || fail "dpkg-shlibdeps returned nothing"

INSTALLED_SIZE="$(du -sk --exclude=DEBIAN "${PKG}" | cut -f1)"
sed -e "s|@VERSION@|${PKG_VERSION}|" \
    -e "s|@DEPENDS@|${SHLIBS}, dbus|" \
    -e "s|@INSTALLED_SIZE@|${INSTALLED_SIZE}|" \
    -e "s|@OTBR_COMMIT@|${OTBR_COMMIT}|" \
    "${SRC}/otbr/debian/control.in" > "${PKG}/DEBIAN/control"
(cd "${PKG}" && find usr -type f -exec md5sum {} + | sort -k2) > "${PKG}/DEBIAN/md5sums"

# 7. Build the .deb with fixed timestamps
find "${PKG}" -exec touch -h -d "@${SOURCE_DATE_EPOCH}" {} +
DEB="${OUT}/otbr-agent_${PKG_VERSION}_amd64.deb"
dpkg-deb --root-owner-group -Zxz --build "${PKG}" "${DEB}"

# 8. Record what was built
{
    echo "built_at_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "base=${PRETTY_NAME}"
    echo "otbr_tag=${OTBR_TAG}"
    echo "otbr_commit=${OTBR_COMMIT}"
    echo "openthread_commit=${OPENTHREAD_COMMIT}"
    echo "cjson_commit=${CJSON_COMMIT}"
    echo "cpphttplib_commit=${CPPHTTPLIB_COMMIT}"
    echo "mbedtls_commit=${MBEDTLS_COMMIT}"
    echo "mbedtls_framework_commit=${MBEDTLS_FRAMEWORK_COMMIT}"
    echo "mbedtls_version=${MBEDTLS_VERSION}"
    echo "cjson_version=${CJSON_VERSION}"
    echo "cpphttplib_version=${CPPHTTPLIB_VERSION}"
    echo "apt_snapshot=${APT_SNAPSHOT}"
    echo "toolchain=$(dpkg-query -W -f='${Package}=${Version} ' \
        gcc g++ libc6-dev libstdc++-15-dev binutils cmake ninja-build dpkg-dev 2>/dev/null)"
    echo "depends=${SHLIBS}, dbus"
    echo "sha256=$(sha256sum "${DEB}" | cut -d' ' -f1)"
} | tee "${OUT}/build-record.txt"
dpkg-deb --info "${DEB}"
dpkg-deb --contents "${DEB}"
echo "OK: ${DEB}"
