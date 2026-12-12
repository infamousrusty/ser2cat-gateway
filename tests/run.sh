#!/usr/bin/env bash
# tests/run.sh: every test of this repository, with one command. The same
# command runs on a workstation and in CI. It never touches the Wyse.
#
#   tests/run.sh [SUITE...]          (default: validate lint unit iso)
#
#   validate     tools/validate-offline.sh with every check, strict
#   lint         workflows (actionlint, zizmor), YAML, spelling, file hygiene,
#                and a secret scan of the working tree and the Git history
#   unit         tests/unit/*.bats under kcov; coverage report in coverage/;
#                fails if a script falls under its floor (tests/coverage-floors.txt)
#   iso          the seed ISO: rules and installer schema, a build, a second
#                build that must be identical, and its late commands against a
#                mock target. Leaves the ISO in iso/out/
#   sbom         SBOMs in sbom/out/ and a vulnerability scan of the OTBR one
#   integration  tests/integration/run.sh: the services under systemd, in
#                containers (Docker only)
#   all          all of the above
#
# Needs Docker or Podman, x86-64 Linux, and network access to fetch the pinned
# inputs (the tools image, tools/ci/tools.lock, the installer schema). Every
# suite except integration then runs inside the tools image (tools/ci/Dockerfile)
# with no network at all.
#
# Environment:
#   APT_SNAPSHOT        archive snapshot for the images, or "current".
#                       Default: APT_SNAPSHOT from otbr/PINNED.
#   OTBR_DEB            a built otbr-agent .deb: added to the seed ISO and
#                       checked by the SBOM and integration suites.
#   OTBR_BUILD_RECORD   its build-record.txt, for the SBOM.
#   WYSE_REQUIRE_ALL    1 = a check that would be skipped fails instead (CI).
#   WYSE_SCAN_GATE      1 = the sbom suite fails on a vulnerability that is
#                       not accepted in tools/sbom/grype.yaml (release, weekly).
#   WYSE_CONTAINER      docker or podman (default: whichever is installed).
#   WYSE_TOOLS_BUILD_ARGS  extra arguments for the tools image build.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"
TOOLS_BIN="${ROOT}/.cache/ci-tools/bin"
SCHEMA="${ROOT}/.cache/autoinstall-schema.json"
GRYPE_DB="${ROOT}/.cache/grype-db"
export SYFT_CHECK_FOR_APP_UPDATE=false GRYPE_CHECK_FOR_APP_UPDATE=false
export GRYPE_DB_CACHE_DIR="${GRYPE_DB}"

say()  { printf '\n######## %s\n' "$*"; }
die()  { printf 'tests/run.sh: %s\n' "$*" >&2; exit 2; }
# check "what" command...: run the command, print PASS or FAIL, keep the result
check() {
    local what="$1"
    shift
    if "$@"; then echo "PASS  ${what}"; else echo "FAIL  ${what}"; return 1; fi
}

# --------------------------------------------------------------------------
# Suites that run inside the tools image
# --------------------------------------------------------------------------
suite_validate() {
    WYSE_VALIDATE_STRICT=1 tools/validate-offline.sh
}

suite_lint() {
    local rc=0 f bad=0
    echo "== Workflows"
    check "actionlint" "${TOOLS_BIN}/actionlint" -color=false .github/workflows/*.yml || rc=1
    check "zizmor" "${TOOLS_BIN}/zizmor" --offline --no-progress --color=never .github || rc=1
    echo "== YAML"
    check "yamllint (CI files)" yamllint -s -c tools/ci/yamllint-ci.yaml .github codecov.yml tools/sbom/grype.yaml || rc=1
    echo "== Spelling"
    check "codespell" codespell . || rc=1
    echo "== Python"
    # Parsed, not compiled to a file: nothing is written into the repository
    check "iso/check-user-data.py parses" \
        python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read(), sys.argv[1])' iso/check-user-data.py || rc=1
    echo "== File hygiene"
    if git grep -nI -E '[[:space:]]+$' -- . ':!docs/design-v1.1.md'; then echo "FAIL  trailing whitespace (see above)"; rc=1
    else echo "PASS  no trailing whitespace"; fi
    while IFS= read -r -d '' f; do
        if [ ! -f "${f}" ] || [ ! -s "${f}" ]; then continue; fi
        if [ "$(tail -c 1 "${f}" | od -An -c | tr -d ' ')" != '\n' ]; then echo "   no final newline: ${f}"; bad=1; fi
        # Not config/: the runbook's install commands set those files' modes
        case "${f}" in config/*) continue ;; esac
        if head -n 1 "${f}" | grep -qE '^#!' && [ ! -x "${f}" ]; then echo "   has a shebang but is not executable: ${f}"; bad=1; fi
    done < <(git ls-files -co --exclude-standard -z)
    if [ "${bad}" -eq 0 ]; then echo "PASS  every file ends with a newline; every script is executable"
    else echo "FAIL  file hygiene (see above)"; rc=1; fi
    echo "== Secrets"
    check "gitleaks: working tree" "${TOOLS_BIN}/gitleaks" dir --no-banner --redact --log-level warn . || rc=1
    if [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = "true" ]; then
        if [ "${WYSE_REQUIRE_ALL:-0}" = "1" ]; then echo "FAIL  gitleaks: history (shallow clone: fetch the full history)"; rc=1
        else echo "SKIP  gitleaks: history (shallow clone)"; fi
    else
        check "gitleaks: whole Git history" "${TOOLS_BIN}/gitleaks" git --no-banner --redact --log-level warn . || rc=1
    fi
    return "${rc}"
}

suite_unit() {
    local rc=0 files=() f floor pct
    while read -r f floor; do
        case "${f}" in '' | \#*) continue ;; esac
        files+=("${ROOT}/${f}")
    done <tests/coverage-floors.txt
    rm -rf coverage
    mkdir -p coverage
    # kcov follows every bash process the tests start and records the lines
    # of the scripts named in tests/coverage-floors.txt. Its standard error
    # is the tests' own trace, including the FAIL lines that negative tests
    # provoke on purpose, so it goes to a file. Test results are on standard
    # output.
    if ! kcov --include-path="$(IFS=,; echo "${files[*]}")" coverage/kcov bats tests/unit 2>coverage/kcov-trace.log; then
        rc=1
        echo "FAIL  a unit test failed (see the \"not ok\" lines above; kcov's trace is coverage/kcov-trace.log)"
        tail -n 15 coverage/kcov-trace.log | sed 's/^/   trace: /'
    fi
    local report="coverage/kcov/bats/coverage.json"
    [ -s "${report}" ] || { echo "FAIL  kcov wrote no report"; return 1; }
    cp coverage/kcov/bats/cobertura.xml coverage/cobertura.xml
    echo
    echo "== Line coverage (floors in tests/coverage-floors.txt)"
    while read -r f floor; do
        case "${f}" in '' | \#*) continue ;; esac
        pct="$(jq -r --arg f "${ROOT}/${f}" '.files[] | select(.file == $f) | .percent_covered' "${report}")"
        if [ -z "${pct}" ]; then echo "FAIL  ${f}: no coverage recorded"; rc=1
        elif awk -v p="${pct}" -v m="${floor}" 'BEGIN { exit !(p >= m) }'; then echo "PASS  ${f}: ${pct}% (floor ${floor}%)"
        else echo "FAIL  ${f}: ${pct}% is under the floor ${floor}%"; rc=1; fi
    done <tests/coverage-floors.txt
    echo "      total: $(jq -r .percent_covered "${report}")% of $(jq -r .total_lines "${report}") lines"
    return "${rc}"
}

suite_iso() {
    local rc=0 deb=() tmp
    echo "== Answers file: rules and the installer's schema"
    python3 iso/check-user-data.py iso/user-data --schema "${SCHEMA}" | grep -E '^(FAIL|RESULT)' || true
    python3 iso/check-user-data.py iso/user-data --schema "${SCHEMA}" >/dev/null || rc=1
    echo "== Build"
    [ -z "${OTBR_DEB:-}" ] || deb=(--otbr-deb "${OTBR_DEB}")
    iso/build-seed-iso.sh --schema "${SCHEMA}" "${deb[@]}" --out iso/out || return 1
    echo "== Second build, must be identical"
    tmp="$(mktemp -d)"
    iso/build-seed-iso.sh --schema "${SCHEMA}" "${deb[@]}" --out "${tmp}" >/dev/null || rc=1
    if cmp -s iso/out/wyse-radio-gateway-seed-*.iso "${tmp}"/wyse-radio-gateway-seed-*.iso; then
        echo "PASS  two builds of the same commit are byte-for-byte identical"
    else echo "FAIL  two builds of the same commit differ"; rc=1; fi
    rm -rf "${tmp}"
    echo "== Late commands against a mock target"
    WYSE_REQUIRE_ALL=0 tests/iso/late-commands.sh "$(ls iso/out/wyse-radio-gateway-seed-*.iso)" || rc=1
    return "${rc}"
}

suite_sbom() {
    local rc=0 args=() out=sbom/out open_high triage=(python3 tools/sbom/check-triage.py)
    [ "${WYSE_SCAN_GATE:-0}" != "1" ] || triage+=(--gate)
    rm -rf "${out}"
    mkdir -p "${out}"
    echo "== SBOM of the otbr-agent package (from otbr/PINNED)"
    [ -z "${OTBR_DEB:-}" ] || args+=(--deb "${OTBR_DEB}")
    [ -z "${OTBR_BUILD_RECORD:-}" ] || args+=(--build-record "${OTBR_BUILD_RECORD}")
    tools/sbom/otbr-sbom.sh "${args[@]}" --out "${out}/otbr-agent.cdx.json" || return 1
    check "syft reads the CycloneDX file and writes SPDX" \
        "${TOOLS_BIN}/syft" convert "${out}/otbr-agent.cdx.json" -q -o "spdx-json=${out}/otbr-agent.spdx.json" || rc=1
    echo "== SBOM of this repository (the GitHub Actions it uses)"
    check "syft scans the repository into ${out}/repository.cdx.json" \
        "${TOOLS_BIN}/syft" scan dir:. -q --source-name wyse-radio-gateway --source-version "$(cat VERSION)" \
        --exclude './.cache/**' --exclude './coverage/**' --exclude './iso/out/**' --exclude './sbom/**' \
        -o "cyclonedx-json=${out}/repository.cdx.json" || rc=1
    [ ! -s "${out}/repository.cdx.json" ] ||
        echo "      $(jq '.components | length' "${out}/repository.cdx.json") components in the repository SBOM"
    echo "== Known vulnerabilities in the otbr-agent package's bundled libraries"
    if "${TOOLS_BIN}/grype" config --load -q -c tools/sbom/grype.yaml >/dev/null; then
        echo "PASS  tools/sbom/grype.yaml loads"
    else echo "FAIL  tools/sbom/grype.yaml does not load"; rc=1; fi
    if [ ! -d "${GRYPE_DB}" ] || [ -z "$(ls -A "${GRYPE_DB}" 2>/dev/null)" ]; then
        "${triage[@]}" tools/sbom/grype.yaml || rc=1
        if [ "${WYSE_REQUIRE_ALL:-0}" = "1" ]; then echo "FAIL  no vulnerability database (it could not be downloaded)"; rc=1
        else echo "SKIP  no vulnerability database here (it could not be downloaded)"; fi
        return "${rc}"
    fi
    export GRYPE_DB_AUTO_UPDATE=false GRYPE_DB_VALIDATE_AGE=false
    # Everything, including what tools/sbom/grype.yaml accepts, for the record
    check "grype scans the SBOM" \
        "${TOOLS_BIN}/grype" "sbom:${out}/otbr-agent.cdx.json" -q -c tools/sbom/grype.yaml --show-suppressed \
        -o "json=${out}/otbr-agent.vulnerabilities.json" -o "table=${out}/otbr-agent.vulnerabilities.txt" || return 1
    cat "${out}/otbr-agent.vulnerabilities.txt"
    # The record's own rules: a reason for every entry, no lapsed acceptance,
    # no entry left over from an older pin
    "${triage[@]}" --scan "${out}/otbr-agent.vulnerabilities.json" tools/sbom/grype.yaml || rc=1
    open_high="$(jq '[.matches[] | select(.vulnerability.severity == "High" or .vulnerability.severity == "Critical")] | length' \
        "${out}/otbr-agent.vulnerabilities.json")"
    echo "      not accepted, High or Critical: ${open_high}; accepted in tools/sbom/grype.yaml: $(jq '.ignoredMatches | length' "${out}/otbr-agent.vulnerabilities.json")"
    if [ "${open_high}" -eq 0 ]; then echo "PASS  no High or Critical finding outside the accepted list"
    elif [ "${WYSE_SCAN_GATE:-0}" = "1" ]; then echo "FAIL  ${open_high} High or Critical finding(s) not accepted in tools/sbom/grype.yaml"; rc=1
    else echo "WARN  ${open_high} High or Critical finding(s) not accepted in tools/sbom/grype.yaml (a release and the weekly scan fail on this)"; fi
    return "${rc}"
}

run_suite() {
    case "$1" in
        validate) suite_validate ;;
        lint) suite_lint ;;
        unit) suite_unit ;;
        iso) suite_iso ;;
        sbom) suite_sbom ;;
        *) die "unknown suite: $1" ;;
    esac
}

if [ "${WYSE_IN_TOOLS_IMAGE:-0}" = "1" ]; then
    rc=0
    for s in "$@"; do
        say "${s}"
        if run_suite "${s}"; then echo "SUITE ${s}: passed"; else echo "SUITE ${s}: FAILED"; rc=1; fi
    done
    # Leave the output files owned by whoever owns the repository
    for d in coverage iso/out sbom/out; do
        if [ -e "${d}" ]; then chown -R --reference="${ROOT}" "${d}" 2>/dev/null || true; fi
    done
    exit "${rc}"
fi

# --------------------------------------------------------------------------
# On the host: fetch the pinned inputs, then run the suites in the tools image
# --------------------------------------------------------------------------
suites=("$@")
[ "${#suites[@]}" -gt 0 ] || suites=(validate lint unit iso)
[ "${suites[*]}" != "all" ] || suites=(validate lint unit iso sbom integration)
inside=()
integration=0
for s in "${suites[@]}"; do
    case "${s}" in
        validate | lint | unit | iso | sbom) inside+=("${s}") ;;
        integration) integration=1 ;;
        -h | --help) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
        *) die "unknown suite: ${s} (see --help)" ;;
    esac
done
has() { case " ${inside[*]:-} " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

CT="${WYSE_CONTAINER:-}"
if [ -z "${CT}" ]; then
    if command -v docker >/dev/null 2>&1; then CT=docker
    elif command -v podman >/dev/null 2>&1; then CT=podman
    else die "needs docker or podman"; fi
fi

rc=0
if [ "${#inside[@]}" -gt 0 ]; then
    want_snapshot="${APT_SNAPSHOT:-}"
    # shellcheck source=otbr/PINNED
    . otbr/PINNED
    SNAP="${want_snapshot:-${APT_SNAPSHOT}}"

    say "Tools image (base ${BASE_IMAGE##*@}, packages from ${SNAP})"
    # shellcheck disable=SC2086  # a list of arguments on purpose
    "${CT}" build ${WYSE_TOOLS_BUILD_ARGS:-} --build-arg "BASE_IMAGE=${BASE_IMAGE}" \
        --build-arg "APT_SNAPSHOT=${SNAP}" -t wyse-tools:latest tools/ci >/dev/null
    "${CT}" run --rm wyse-tools:latest cat /etc/wyse-tools-packages.txt |
        grep -E '^(bats|kcov|shellcheck|yamllint|xorriso|nftables|systemd|jq)=' | tr '\n' ' '
    echo

    if has lint; then tools/ci/install-tools.sh actionlint zizmor gitleaks; fi
    if has sbom; then
        tools/ci/install-tools.sh syft grype
        # The scan itself runs without network, so fetch the database first.
        if ! "${TOOLS_BIN}/grype" db update -q; then echo "note: the vulnerability database could not be downloaded"; fi
    fi
    if has iso; then
        # The installer's own schema, pinned by commit and SHA-256 (iso/PINNED)
        # shellcheck source=iso/PINNED
        . iso/PINNED
        mkdir -p "$(dirname "${SCHEMA}")"
        if [ ! -s "${SCHEMA}" ] || [ "$(sha256sum "${SCHEMA}" | cut -d' ' -f1)" != "${AUTOINSTALL_SCHEMA_SHA256}" ]; then
            curl -fsSL --proto '=https' --tlsv1.2 --retry 3 --max-time 120 -o "${SCHEMA}.tmp" "${AUTOINSTALL_SCHEMA_URL}" ||
                die "cannot download the installer schema (${AUTOINSTALL_SCHEMA_URL})"
            [ "$(sha256sum "${SCHEMA}.tmp" | cut -d' ' -f1)" = "${AUTOINSTALL_SCHEMA_SHA256}" ] ||
                die "the installer schema's SHA-256 is not the one in iso/PINNED"
            mv "${SCHEMA}.tmp" "${SCHEMA}"
        fi
    fi

    # The repository is mounted at its own path, so file names in the coverage
    # report are the same inside and outside. CAP_NET_ADMIN: nft needs it even
    # to check a ruleset. No network: nothing in these suites may fetch.
    run=("${CT}" run --rm --network none --cap-add NET_ADMIN
        -e WYSE_IN_TOOLS_IMAGE=1 -e WYSE_TEST_CONTAINER=1
        -e "WYSE_REQUIRE_ALL=${WYSE_REQUIRE_ALL:-0}" -e "WYSE_SCAN_GATE=${WYSE_SCAN_GATE:-0}"
        -v "${ROOT}:${ROOT}" -w "${ROOT}")
    for v in OTBR_DEB OTBR_BUILD_RECORD; do
        if [ -n "${!v:-}" ]; then
            p="$(readlink -f "${!v}")"
            [ -f "${p}" ] || die "${v}: no such file: ${!v}"
            run+=(-e "${v}=${p}" -v "${p}:${p}:ro")
        fi
    done
    [ -z "${SOURCE_DATE_EPOCH:-}" ] || run+=(-e "SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH}")
    "${run[@]}" wyse-tools:latest tests/run.sh "${inside[@]}" || rc=1

    if has iso && ls iso/out/wyse-radio-gateway-seed-*.iso >/dev/null 2>&1; then
        say "iso: late commands with a kernel mount (privileged, throwaway container)"
        # Read-only repository, no network. Privileged for the loop device only.
        "${CT}" run --rm --network none --privileged -e WYSE_TEST_CONTAINER=1 \
            -e "WYSE_REQUIRE_ALL=${WYSE_REQUIRE_ALL:-0}" -v "${ROOT}:${ROOT}:ro" -w "${ROOT}" \
            wyse-tools:latest tests/iso/late-commands.sh "$(ls iso/out/wyse-radio-gateway-seed-*.iso)" --real |
            grep -E '^(==|PASS  kernel|FAIL|SKIP|RESULT|STRICT)' || rc=1
    fi
fi

if [ "${integration}" -eq 1 ]; then
    say "integration"
    [ "${CT}" = "docker" ] || die "the integration suite needs docker"
    if tests/integration/run.sh; then echo "SUITE integration: passed"; else echo "SUITE integration: FAILED"; rc=1; fi
fi

echo
if [ "${rc}" -eq 0 ]; then echo "ALL SUITES PASSED: ${suites[*]}"; else echo "A SUITE FAILED (see above): ${suites[*]}"; fi
exit "${rc}"
