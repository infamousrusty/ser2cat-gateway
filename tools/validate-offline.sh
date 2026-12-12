#!/usr/bin/env bash
# validate-offline.sh: check this repository on a workstation, never on the Wyse.
#
# 1. Every file under config/ with placeholders must FAIL the placeholder check
#    as committed (so a file copied without editing can never pass).
# 2. Rendered with tools/sample-values.env, every file must pass it.
# 3. Rendered files are checked by the real tools where installed:
#    nft -c, yamllint, sshd -t, chronyd -p, udevadm verify, systemd-analyze
#    verify (standalone units), shellcheck. Missing tools are reported as SKIP.
# 4. The documents agree with the files: every installed file is documented,
#    every "runbook step N" names a real step, every relative link resolves,
#    and one version number is used throughout (the VERSION file).
# 5. The seed ISO's answers file keeps its rules (iso/check-user-data.py).
#
# Usage: tools/validate-offline.sh        (from the repository root)
# Writes only to a temporary directory, which it removes.
#
# A check whose tool is missing prints SKIP, never PASS. With
# WYSE_VALIDATE_STRICT=1 (set by tests/run.sh and CI) a SKIP is a failure, so
# a full run cannot quietly lose a check.
set -uo pipefail

# WYSE_REPO_ROOT is for the unit tests only: it points the script at a copy of
# the repository.
ROOT="${WYSE_REPO_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "${ROOT}" || exit 2
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
PH="$(paste -sd'|' tools/placeholders.txt)"
fails=0
skips=0
pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'SKIP  %s\n' "$*"; skips=$((skips + 1)); }
note() { printf 'NOTE  %s\n' "$*"; }

# Non-comment lines that still hold a placeholder
leftover() { grep -nwE "${PH}" "$1" | grep -vE '^[0-9]+:[[:space:]]*(#|//)'; }

render() { # render SRC DST
    local args=() k v
    while IFS='=' read -r k v; do
        [[ -z "${k}" || "${k}" == \#* ]] && continue
        v="$(printf '%s' "${v}" | sed 's/[|&\\]/\\&/g')"
        args+=(-e "/^[[:space:]]*(#|\/\/)/! s|\\b${k}\\b|${v}|g")
    done <tools/sample-values.env
    sed -E "${args[@]}" "$1" >"$2"
}

echo "== Placeholder checks"
while IFS= read -r -d '' f; do
    rel="${f#config/}"
    mkdir -p "${TMP}/$(dirname "${rel}")"
    render "${f}" "${TMP}/${rel}"
    if grep -qwE "${PH}" "${f}" && leftover "${f}" >/dev/null; then
        pass "${rel}: as committed, fails (placeholders present)"
    fi
    if leftover "${TMP}/${rel}" >/dev/null; then
        fail "${rel}: placeholders left after rendering"
    fi
done < <(find config -type f -print0 | sort -z)
echo "   (files without a line above have no placeholders)"

echo "== Documentation coverage"
# Every installed file must have a row in docs/configuration.md.
undocumented=0
while IFS= read -r -d '' f; do
    case "${f}" in */README.md) continue ;; esac
    if ! grep -qF "\`${f}\`" docs/configuration.md; then
        printf '   not in docs/configuration.md: %s\n' "${f}"; undocumented=1
    fi
done < <(find config health -type f -print0 | sort -z)
if [ "${undocumented}" -eq 0 ]; then pass "every file under config/ and health/ is documented"
else fail "files missing from docs/configuration.md (see above)"; fi

echo "== Runbook references"
# A comment or a document that says "runbook step 15.3" must name a step that
# exists. Steps are the numbered headings of docs/runbook.md.
steps=" $(sed -nE 's/^#{2,3} ([0-9]+(\.[0-9]+)?)\.? .*/\1/p' docs/runbook.md | tr '\n' ' ')"
badrefs=0
while IFS= read -r hit; do
    file="${hit%%:*}"; rest="${hit#*:}"; line="${rest%%:*}"; text="${rest#*:}"
    for num in $(printf '%s' "${text}" | grep -oE '[0-9]+(\.[0-9]+)?'); do
        case "${steps}" in *" ${num} "*) ;; *)
            printf '   %s:%s: no runbook step %s (%s)\n' "${file}" "${line}" "${num}" "${text}"; badrefs=1 ;;
        esac
    done
done < <(grep -rnoiE "runbook('s)?[ ,(]{1,3}(steps?|sections?) [0-9]+(\.[0-9]+)?(( and |, | to |–)[0-9]+(\.[0-9]+)?)*" \
    config health otbr iso tools tests docs README.md ARCHITECTURE.md CHANGELOG.md \
    --exclude=design-v1.1.md --exclude='*.bats' --exclude-dir=out 2>/dev/null)
if [ "${badrefs}" -eq 0 ]; then pass "every runbook step named in a file or document exists"
else fail "references to runbook steps that do not exist (see above)"; fi

echo "== Links between documents"
# A relative Markdown link must point at a file in the repository.
badlinks=0
while IFS= read -r -d '' md; do
    while IFS= read -r target; do
        target="${target%%#*}"
        [ -n "${target}" ] || continue
        if [ ! -e "$(dirname "${md}")/${target}" ]; then
            printf '   %s: link to missing file %s\n' "${md}" "${target}"; badlinks=1
        fi
    done < <(grep -oE '\]\([^)[:space:]]+\)' "${md}" | sed -E 's/^\]\(//; s/\)$//' | grep -vE '^(https?:|mailto:|#)')
done < <(find . -name '*.md' -not -path './.git/*' -not -path './.cache/*' -print0 | sort -z)
if [ "${badlinks}" -eq 0 ]; then pass "every relative link in a Markdown file resolves"
else fail "broken links (see above)"; fi

echo "== Version"
# One version number: the VERSION file. The documents' headers and the newest
# changelog entry must carry it.
VERSION="$(cat VERSION 2>/dev/null)"
if [[ "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    badver=0
    for f in README.md docs/runbook.md docs/components.md docs/configuration.md docs/traceability.md; do
        if ! sed -n '3p' "${f}" | grep -qE "(Version |v)${VERSION//./\\.}( |\$)"; then
            printf '   %s: line 3 does not name version %s\n' "${f}" "${VERSION}"; badver=1
        fi
    done
    if ! grep -qE "^## Implementation status \(repository v${VERSION//./\\.}," ARCHITECTURE.md; then
        printf '   ARCHITECTURE.md: the implementation status heading does not name v%s\n' "${VERSION}"; badver=1
    fi
    newest="$(sed -nE 's/^## \[([0-9]+\.[0-9]+\.[0-9]+)\].*/\1/p' CHANGELOG.md | head -n 1)"
    if [ "${newest}" != "${VERSION}" ]; then
        printf '   CHANGELOG.md: the newest entry is %s, not %s\n' "${newest:-missing}" "${VERSION}"; badver=1
    fi
    if [ "${badver}" -eq 0 ]; then pass "VERSION ${VERSION} is the version in the documents and the changelog"
    else fail "version numbers disagree (see above)"; fi
else fail "VERSION file is missing or not MAJOR.MINOR.PATCH"; fi

echo "== Secrets on sudo command lines (docs)"
# sudo and sudo-rs log every command line they run, and the journal goes to
# mon-01 from phase 8. A runbook line that expands a secret variable on a
# sudo command line would put that secret in the logs.
SECRET_VARS='NUT_PASSWORD|DS|DATASET|NETWORK_KEY|PSKC|TOKEN|PASSWORD|PASSPHRASE|SECRET'
if hits="$(grep -nE "(^|[;&|[:space:]])sudo[[:space:]].*\\$\\{?(${SECRET_VARS})\\b" docs/*.md)"; then
    printf '%s\n' "${hits}"
    fail "secret variable on a sudo command line (see above)"
else pass "no secret variable on a sudo command line"; fi

echo "== Tool checks on rendered files"
if command -v nft >/dev/null; then
    if [ "$(id -u)" -eq 0 ]; then n=(nft); else n=(unshare -rn nft); fi
    # nft needs the kernel's netfilter interface even to check a file. Root in
    # a container without CAP_NET_ADMIN, or a host that forbids user
    # namespaces, cannot reach it: that is a skip, not a verdict on the file.
    if ! "${n[@]}" list tables >/dev/null 2>&1; then
        skip "nft (no netfilter access here: needs root with CAP_NET_ADMIN, or user namespaces)"
    else
        if "${n[@]}" -c -f "${TMP}/etc/nftables.conf"; then pass "nft -c rendered nftables.conf"
        else fail "nft -c rendered nftables.conf"; fi
        if "${n[@]}" -c -f config/etc/nftables.conf >/dev/null 2>&1; then fail "nft -c accepts the unrendered file"
        else pass "nft -c rejects the unrendered file"; fi
    fi
else skip "nft"; fi

if command -v yamllint >/dev/null; then
    if yamllint -c tools/yamllint.yaml "${TMP}/etc/ser2net.yaml" "${TMP}/etc/netplan/60-wyse.yaml"; then
        pass "yamllint ser2net.yaml and 60-wyse.yaml"
    else fail "yamllint"; fi
else skip "yamllint"; fi

if command -v sshd >/dev/null && command -v ssh-keygen >/dev/null; then
    ssh-keygen -q -t ed25519 -N '' -f "${TMP}/hostkey" >/dev/null
    printf 'HostKey %s\nInclude %s\n' "${TMP}/hostkey" \
        "${TMP}/etc/ssh/sshd_config.d/10-wyse-gateway.conf" >"${TMP}/sshd_config"
    if sshd -t -f "${TMP}/sshd_config" 2>"${TMP}/sshd.err"; then pass "sshd -t"
    elif grep -qiE 'user|privilege separation' "${TMP}/sshd.err"; then skip "sshd -t (needs root here)"
    else fail "sshd -t: $(head -1 "${TMP}/sshd.err")"; fi
else skip "sshd"; fi

if command -v chronyd >/dev/null; then
    # The file targets chrony 4.8 (Ubuntu 26.04). Older chronyd, such as 4.5 on
    # Ubuntu 24.04, rejects the leapseclist directive, so it cannot judge it.
    cv="$(chronyd -v 2>/dev/null | sed -nE 's/.*version ([0-9]+)\.([0-9]+).*/\1 \2/p')"
    read -r cmaj cmin <<<"${cv:-0 0}"
    if [ "${cmaj}" -lt 4 ] || { [ "${cmaj}" -eq 4 ] && [ "${cmin}" -lt 8 ]; }; then
        skip "chronyd -p (chrony ${cmaj}.${cmin} here; the file needs 4.8 as on Ubuntu 26.04)"
    elif chronyd -p -f "${TMP}/etc/chrony/chrony.conf" >/dev/null 2>&1; then pass "chronyd -p"
    else fail "chronyd -p"; fi
else skip "chronyd"; fi

if command -v udevadm >/dev/null && udevadm verify --help >/dev/null 2>&1; then
    if udevadm verify "${TMP}/etc/udev/rules.d/90-wyse-radios.rules" >/dev/null; then pass "udevadm verify"
    else fail "udevadm verify"; fi
else skip "udevadm verify"; fi

if command -v systemd-analyze >/dev/null; then
    mkdir -p "${TMP}/units"
    cp "${TMP}/etc/systemd/system/rtl-tcp.service" health/wyse-health.service \
       health/wyse-health.timer "${TMP}/units/"
    # At the default log level, so that a setting systemd does not know or
    # cannot parse is reported: systemd only warns and then ignores the line,
    # which for a sandbox setting means it silently does not apply. Lines about
    # this machine (no bus, programs not installed here, no IPv6) are dropped;
    # anything left is a finding. The exit status is not used: it is non-zero
    # wherever the units' programs are not installed, and zero for a setting
    # systemd ignores.
    (cd "${TMP}/units" && systemd-analyze verify --man=no \
        ./rtl-tcp.service ./wyse-health.service ./wyse-health.timer) >"${TMP}/sd.log" 2>&1
    grep -vE 'Failed to connect|is not executable: No such file|kernel does not support IPv6|^[[:space:]]*$' \
        "${TMP}/sd.log" >"${TMP}/sd.findings" || true
    if [ -s "${TMP}/sd.findings" ]; then
        sed 's/^/   /' "${TMP}/sd.findings"
        fail "systemd-analyze verify (see above)"
    else pass "systemd-analyze verify rtl-tcp, wyse-health service and timer"; fi
    note "drop-ins need the packaged units: tests/integration/run.sh checks them under systemd"
else skip "systemd-analyze"; fi

# Every file that starts with a shell shebang, wherever it is.
scripts=()
while IFS= read -r -d '' f; do
    if head -n 1 "${f}" | grep -qE '^#!.*\b(ba)?sh\b'; then scripts+=("${f}"); fi
done < <(find config health iso otbr tests tools -type f -not -name '*.bats' -not -path '*/out/*' -print0 | sort -z)
if command -v shellcheck >/dev/null; then
    if shellcheck -x -s bash "${scripts[@]}"; then pass "shellcheck (${#scripts[@]} scripts)"
    else fail "shellcheck"; fi
else skip "shellcheck"; fi

echo "== Seed ISO answers file"
if command -v python3 >/dev/null && python3 -c 'import yaml' 2>/dev/null; then
    if python3 iso/check-user-data.py iso/user-data >"${TMP}/iso-check.log" 2>&1; then
        pass "iso/user-data keeps its rules ($(grep -c '^PASS' "${TMP}/iso-check.log") checked)"
    else
        grep -E '^FAIL' "${TMP}/iso-check.log" | sed 's/^/   /'
        fail "iso/user-data breaks a rule (see above)"
    fi
    note "installer schema: tests/run.sh iso checks it (needs the pinned schema file)"
else skip "iso/check-user-data.py (needs python3 with PyYAML)"; fi

echo
if [ "${WYSE_VALIDATE_STRICT:-0}" = "1" ] && [ "${skips}" -gt 0 ]; then
    echo "STRICT: ${skips} check(s) were skipped; a full run must run them all"
    fails=$((fails + skips))
fi
if [ "${fails}" -eq 0 ]; then
    echo "RESULT: all checks passed$([ "${skips}" -gt 0 ] && echo " (${skips} skipped: not a full run)")"
else echo "RESULT: ${fails} check(s) failed"; fi
exit $(( fails > 0 ))
