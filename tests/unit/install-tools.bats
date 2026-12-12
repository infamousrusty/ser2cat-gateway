#!/usr/bin/env bats
# Unit tests for tools/ci/install-tools.sh. No network: curl is replaced by a
# stub that hands back a local archive, and the lock file is a test one.

load helpers

setup() {
    INSTALL="${REPO}/tools/ci/install-tools.sh"
    T="${BATS_TEST_TMPDIR}"
    export WYSE_CI_TOOLS_DIR="${T}/dest"
    export WYSE_CI_TOOLS_LOCK="${T}/tools.lock"
    # An archive holding one "tool"
    mkdir -p "${T}/pkg" "${T}/stub"
    printf '#!/bin/sh\necho demo 1.0\n' >"${T}/pkg/demo"
    chmod +x "${T}/pkg/demo"
    echo "not wanted" >"${T}/pkg/EXTRA"
    tar -czf "${T}/demo.tar.gz" -C "${T}/pkg" demo EXTRA
    SHA="$(sha256sum "${T}/demo.tar.gz" | cut -d' ' -f1)"
    # curl stub: writes the archive to the file named after -o, and logs the call
    cat >"${T}/stub/curl" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"${T}/curl.log"
[ -e "${T}/curl-fails" ] && exit 22
while [ "\$#" -gt 0 ]; do [ "\$1" = "-o" ] && { cp "${T}/demo.tar.gz" "\$2"; exit 0; }; shift; done
exit 2
STUB
    chmod +x "${T}/stub/curl"
    OLDPATH="${PATH}"
    export PATH="${T}/stub:${PATH}"
    lock "demo 1.0 ${SHA} demo https://example.invalid/demo.tar.gz"
}

teardown() { export PATH="${OLDPATH}"; }

lock() { printf '# test lock\n\n%s\n' "$@" >"${WYSE_CI_TOOLS_LOCK}"; }

@test "installs a tool whose archive matches the lock, and only the named file" {
    run "${INSTALL}"
    echo "${output}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"installed demo 1.0"* ]]
    [ "$("${WYSE_CI_TOOLS_DIR}/bin/demo")" = "demo 1.0" ]
    [ ! -e "${WYSE_CI_TOOLS_DIR}/bin/EXTRA" ]
    grep -q -- "--proto =https" "${T}/curl.log"
    grep -q "https://example.invalid/demo.tar.gz" "${T}/curl.log"
}

@test "refuses an archive whose SHA-256 is not the locked one, and installs nothing" {
    lock "demo 1.0 $(printf '0%.0s' {1..64}) demo https://example.invalid/demo.tar.gz"
    run "${INSTALL}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"is not the locked"* ]]
    [ ! -e "${WYSE_CI_TOOLS_DIR}/bin/demo" ]
}

@test "keeps a tool that is already installed at the locked version, without a download" {
    run "${INSTALL}"
    [ "${status}" -eq 0 ]
    : >"${T}/curl.log"
    run "${INSTALL}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"kept      demo 1.0"* ]]
    [ ! -s "${T}/curl.log" ]
}

@test "installs again when the lock moves to another version or checksum" {
    run "${INSTALL}"
    [ "${status}" -eq 0 ]
    lock "demo 1.1 ${SHA} demo https://example.invalid/demo-1.1.tar.gz"
    run "${INSTALL}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"installed demo 1.1"* ]]
}

@test "offline mode: a missing tool is an error, an installed one is kept" {
    WYSE_CI_TOOLS_OFFLINE=1 run "${INSTALL}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"downloads are off"* ]]
    [ ! -s "${T}/curl.log" ]
    run "${INSTALL}"
    [ "${status}" -eq 0 ]
    WYSE_CI_TOOLS_OFFLINE=1 run "${INSTALL}"
    [ "${status}" -eq 0 ]
}

@test "a failed download, a missing file in the archive and a bad lock line are errors" {
    touch "${T}/curl-fails"
    run "${INSTALL}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"download failed"* ]]
    rm "${T}/curl-fails"
    lock "demo 1.0 ${SHA} not-in-archive https://example.invalid/demo.tar.gz"
    run "${INSTALL}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"not-in-archive is not in the archive"* ]]
    lock "demo 1.0 ${SHA} demo http://example.invalid/demo.tar.gz"
    run "${INSTALL}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"bad lock line for demo"* ]]
    lock "demo 1.0 tooshort demo https://example.invalid/demo.tar.gz"
    run "${INSTALL}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"bad lock line for demo"* ]]
}

@test "named tools: only those are installed, and an unknown name is an error" {
    lock "demo 1.0 ${SHA} demo https://example.invalid/demo.tar.gz" \
         "other 2.0 ${SHA} demo https://example.invalid/other.tar.gz"
    run "${INSTALL}" other
    [ "${status}" -eq 0 ]
    [ -x "${WYSE_CI_TOOLS_DIR}/bin/other" ]
    [ ! -e "${WYSE_CI_TOOLS_DIR}/bin/demo" ]
    run "${INSTALL}" nosuchtool
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"nothing in the lock matches"* ]]
    run "${INSTALL}" demo nosuchtool
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"a requested tool is not in the lock"* ]]
}

@test "the real lock file is well formed: five fields, https URLs, 64-digit checksums" {
    n=0
    while read -r name version sha member url rest; do
        case "${name}" in '' | \#*) continue ;; esac
        [ -z "${rest}" ]
        [[ "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
        [[ "${sha}" =~ ^[0-9a-f]{64}$ ]]
        [[ "${url}" == https://github.com/*/releases/download/* ]]
        [[ "${url}" == *"${version}"* ]]
        [ -n "${member}" ]
        n=$((n + 1))
    done <"${REPO}/tools/ci/tools.lock"
    [ "${n}" -ge 5 ]
}
