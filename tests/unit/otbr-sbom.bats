#!/usr/bin/env bats
# Unit tests for tools/sbom/otbr-sbom.sh, on a copy of the repository.

load helpers

setup() {
    command -v jq >/dev/null 2>&1 || skip "jq is not installed here"
    SBOM="${REPO}/tools/sbom/otbr-sbom.sh"
    C="${BATS_TEST_TMPDIR}/repo"
    copy_repo "${C}"
    export WYSE_REPO_ROOT="${C}"
    OUT="${BATS_TEST_TMPDIR}/otbr.cdx.json"
    # shellcheck source=otbr/PINNED
    . "${C}/otbr/PINNED"
}

# A stand-in package whose checksum is recorded in the copy's SHA256SUMS
fake_deb() {
    DEB="${BATS_TEST_TMPDIR}/otbr-agent_${PKG_VERSION}_amd64.deb"
    echo "stand-in for the package" >"${DEB}"
    sed -i "/otbr-agent_${PKG_VERSION}_amd64.deb\$/d" "${C}/otbr/SHA256SUMS"
    (cd "${BATS_TEST_TMPDIR}" && sha256sum "$(basename "${DEB}")") >>"${C}/otbr/SHA256SUMS"
    DEB_SHA="$(sha256sum "${DEB}" | cut -d' ' -f1)"
}
record() { # record FILE: a build record that agrees with otbr/PINNED
    # The real record ends its toolchain line with a space; so does this one.
    local sp=" "
    cat >"$1" <<REC
otbr_commit=${OTBR_COMMIT}
openthread_commit=${OPENTHREAD_COMMIT}
mbedtls_commit=${MBEDTLS_COMMIT}
apt_snapshot=${APT_SNAPSHOT}
toolchain=gcc=4:15.2.0-5ubuntu1 cmake=4.2.3-2ubuntu2${sp}
depends=libc6 (>= 2.42), dbus
sha256=${DEB_SHA}
REC
}

@test "writes CycloneDX 1.6 with the package and every bundled component from otbr/PINNED" {
    run "${SBOM}" --out "${OUT}"
    echo "${output}"
    [ "${status}" -eq 0 ]
    [ "$(jq -r '.bomFormat + " " + .specVersion' "${OUT}")" = "CycloneDX 1.6" ]
    [ "$(jq -r '.metadata.component.name + " " + .metadata.component.version' "${OUT}")" = "otbr-agent ${PKG_VERSION}" ]
    [ "$(jq -r '[.components[].name] | sort | join(" ")' "${OUT}")" = "cjson cpp-httplib mbedtls mbedtls-framework openthread ot-br-posix" ]
    [ "$(jq -r '.components[] | select(.name == "ot-br-posix") | .purl' "${OUT}")" = "pkg:github/openthread/ot-br-posix@${OTBR_COMMIT}" ]
    [ "$(jq -r '.components[] | select(.name == "openthread") | .version' "${OUT}")" = "${OPENTHREAD_COMMIT}" ]
    [ "$(jq -r '.components[] | select(.name == "mbedtls") | .version' "${OUT}")" = "${MBEDTLS_VERSION}" ]
    [ "$(jq -r '.components[] | select(.name == "cjson") | .version' "${OUT}")" = "${CJSON_VERSION}" ]
    [ "$(jq -r '.components[] | select(.name == "cpp-httplib") | .version' "${OUT}")" = "${CPPHTTPLIB_VERSION}" ]
    # The package hash is the recorded one
    [ "$(jq -r '.metadata.component.hashes[0].content' "${OUT}")" = "$(awk '!/^#/ && NF == 2 {print $1}' "${C}/otbr/SHA256SUMS")" ]
    [[ "${output}" == *"file not given"* ]]
}

@test "components a scanner can match carry a CPE with the release number; commit-only ones do not" {
    run "${SBOM}" --out "${OUT}"
    [ "${status}" -eq 0 ]
    [ "$(jq -r '.components[] | select(.name == "mbedtls") | .cpe' "${OUT}")" = "cpe:2.3:a:arm:mbed_tls:${MBEDTLS_VERSION}:*:*:*:*:*:*:*" ]
    [ "$(jq -r '.components[] | select(.name == "cjson") | .cpe' "${OUT}")" = "cpe:2.3:a:davegamble:cjson:${CJSON_VERSION}:*:*:*:*:*:*:*" ]
    [ "$(jq -r '.components[] | select(.name == "cpp-httplib") | .cpe' "${OUT}")" = "cpe:2.3:a:yhirose:cpp-httplib:${CPPHTTPLIB_VERSION}:*:*:*:*:*:*:*" ]
    [ "$(jq -r '.components[] | select(.name == "openthread") | has("cpe")' "${OUT}")" = "false" ]
    [ "$(jq -r '.components[] | select(.name == "mbedtls-framework") | .scope' "${OUT}")" = "excluded" ]
}

@test "every component has a licence, a source link and its commit; the dependency graph is complete" {
    run "${SBOM}" --out "${OUT}"
    [ "${status}" -eq 0 ]
    [ "$(jq '[.components[] | select((.licenses | length) == 0)] | length' "${OUT}")" -eq 0 ]
    [ "$(jq '[.components[] | select(.externalReferences[0].type != "vcs")] | length' "${OUT}")" -eq 0 ]
    [ "$(jq '[.components[] | select([.properties[] | select(.name == "wyse:commit") | .value | test("^[0-9a-f]{40}$")] | length != 1)] | length' "${OUT}")" -eq 0 ]
    # every ref in the graph is a known bom-ref
    [ "$(jq -r '([.metadata.component."bom-ref"] + [.components[]."bom-ref"]) as $known
                | [.dependencies[] | .ref, .dependsOn[]] | map(select(. as $r | $known | index($r) | not)) | length' "${OUT}")" -eq 0 ]
}

@test "the same inputs give the same file, and the serial number follows the contents" {
    run "${SBOM}" --out "${OUT}"
    [ "${status}" -eq 0 ]
    run "${SBOM}" --out "${OUT}.2"
    [ "${status}" -eq 0 ]
    cmp "${OUT}" "${OUT}.2"
    jq -r .serialNumber "${OUT}" | grep -qE '^urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-8[0-9a-f]{3}-[0-9a-f]{12}$'
    [ "$(jq -r .metadata.timestamp "${OUT}")" = "2026-12-12T00:00:00Z" ]
    SOURCE_DATE_EPOCH=0 run "${SBOM}" --out "${OUT}.3"
    [ "${status}" -eq 0 ]
    [ "$(jq -r .metadata.timestamp "${OUT}.3")" = "1970-01-01T00:00:00Z" ]
    [ "$(jq -r .serialNumber "${OUT}")" != "$(jq -r .serialNumber "${OUT}.3")" ]
}

@test "a package file is accepted only if it is the recorded build" {
    fake_deb
    run "${SBOM}" --deb "${DEB}" --out "${OUT}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"checked against the file"* ]]
    [ "$(jq -r '.metadata.component.properties[] | select(.name == "wyse:package-sha256-checked-against-file") | .value' "${OUT}")" = "true" ]
    echo "tampered" >>"${DEB}"
    run "${SBOM}" --deb "${DEB}" --out "${OUT}.bad"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"is not the recorded"* ]]
    [ ! -e "${OUT}.bad" ]
    run "${SBOM}" --deb "${BATS_TEST_TMPDIR}/missing.deb" --out "${OUT}.bad"
    [ "${status}" -ne 0 ]
}

@test "a build record adds the toolchain, and one from another build is refused" {
    fake_deb
    record "${BATS_TEST_TMPDIR}/build-record.txt"
    run "${SBOM}" --deb "${DEB}" --build-record "${BATS_TEST_TMPDIR}/build-record.txt" --out "${OUT}"
    echo "${output}"
    [ "${status}" -eq 0 ]
    [ "$(jq -r '.metadata.component.properties[] | select(.name == "wyse:build:toolchain") | .value' "${OUT}")" = "gcc=4:15.2.0-5ubuntu1 cmake=4.2.3-2ubuntu2" ]
    [ "$(jq -r '.metadata.component.properties[] | select(.name == "wyse:runtime-depends") | .value' "${OUT}")" = "libc6 (>= 2.42), dbus" ]
    for field in otbr_commit openthread_commit mbedtls_commit apt_snapshot sha256; do
        record "${BATS_TEST_TMPDIR}/r.txt"
        sed -i "s/^${field}=.*/${field}=something-else/" "${BATS_TEST_TMPDIR}/r.txt"
        run "${SBOM}" --build-record "${BATS_TEST_TMPDIR}/r.txt" --out "${OUT}.bad"
        [ "${status}" -ne 0 ] || { echo "accepted a record with another ${field}"; return 1; }
        [[ "${output}" == *"build record"* ]]
    done
    run "${SBOM}" --build-record "${BATS_TEST_TMPDIR}/missing.txt" --out "${OUT}.bad"
    [ "${status}" -ne 0 ]
}

@test "a pin that is missing or not a full commit ID stops the script" {
    sed -i '/^CJSON_VERSION=/d' "${C}/otbr/PINNED"
    run "${SBOM}" --out "${OUT}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"CJSON_VERSION is not set in otbr/PINNED"* ]]
    git -C "${C}" checkout -q -- otbr/PINNED
    sed -i 's/^MBEDTLS_COMMIT=.*/MBEDTLS_COMMIT=82e6999/' "${C}/otbr/PINNED"
    run "${SBOM}" --out "${OUT}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"MBEDTLS_COMMIT in otbr/PINNED is not a full commit ID"* ]]
}

@test "a package with no recorded checksum, bad arguments and a missing Git history are errors" {
    sed -i '/_amd64.deb$/d' "${C}/otbr/SHA256SUMS"
    run "${SBOM}" --out "${OUT}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"has no SHA-256 in otbr/SHA256SUMS"* ]]
    git -C "${C}" checkout -q -- otbr/SHA256SUMS
    run "${SBOM}" --nonsense
    [ "${status}" -ne 0 ]
    run "${SBOM}" --out
    [ "${status}" -ne 0 ]
    run "${SBOM}" --help
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"--build-record FILE"* ]]
    SOURCE_DATE_EPOCH=soon run "${SBOM}" --out "${OUT}"
    [ "${status}" -ne 0 ]
    mkdir "${BATS_TEST_TMPDIR}/plain"
    (cd "${C}" && tar -cf - --exclude=.git .) | tar -xf - -C "${BATS_TEST_TMPDIR}/plain"
    WYSE_REPO_ROOT="${BATS_TEST_TMPDIR}/plain" GIT_CEILING_DIRECTORIES="${BATS_TEST_TMPDIR}" run "${SBOM}" --out "${OUT}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"set SOURCE_DATE_EPOCH"* ]]
}
